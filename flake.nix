{
  description = "nxube: typed, reproducible Kubernetes packages and releases in pure Nix";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;
      # x86_64-darwin is omitted: nixpkgs 26.11 dropped support for it.
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      forAllSystems = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
      # Generated reference pages (task 6.1); the app list feeds the apps page.
      referenceDocs =
        pkgs:
        import ./generator/docs.nix {
          inherit pkgs lib;
          nxube = self.lib;
          src = self;
          flakeApps = self.apps.${pkgs.stdenv.hostPlatform.system};
        };
    in
    {
      lib = import ./lib { inherit lib; };

      templates.default = {
        path = ./template;
        description = "A release flake with one package and one release";
      };

      packages = forAllSystems (pkgs: {
        docs-site = (import ./tests/docs.nix { inherit pkgs lib; src = self; }).docs-site;
        # The pages `nix run .#generate-docs` writes to docs/reference/generated/.
        docs-reference = (referenceDocs pkgs).reference;
        # Rendered example release: nix build .#example-web-app
        example-web-app = self.lib.renderRelease { inherit pkgs; } {
          name = "shop";
          config = (self.lib.evalRelease { modules = [ ./examples/web-app/release.nix ]; }).config;
        };
      });

      # Tests that need import-from-derivation (YAML input). Not part of
      # `checks`, so `nix flake check --no-allow-import-from-derivation` works.
      # Run: nix build .#ifdChecks.crd-from-yaml
      legacyPackages = forAllSystems (pkgs: {
        # Values reference per package: nix build .#docs.<package>
        docs = lib.mapAttrs (_: self.lib.packageDocs { inherit pkgs; }) (import ./examples/packages.nix);

        ifdChecks =
          (import ./tests/yaml.nix {
            inherit pkgs lib;
            nxube = self.lib;
            src = self;
          }).ifdChecks;
      });

      apps = forAllSystems (pkgs: {
        generate-schemas = {
          type = "app";
          program = lib.getExe (import ./generator { inherit pkgs lib; }).app;
          meta.description = "Regenerate schemas/k8s-<minor>/ from the pinned Kubernetes OpenAPI spec";
        };
        bench = {
          type = "app";
          program = lib.getExe (
            import ./tests/bench {
              inherit pkgs lib;
              src = self;
              nixpkgsSrc = nixpkgs;
            }
          );
          meta.description = "Time evaluation of the ~30-kind benchmark release against the 2 s budget";
        };
        update-golden = {
          type = "app";
          program = lib.getExe
            (import ./tests/golden.nix {
              inherit pkgs lib;
              nxube = self.lib;
              src = self;
            }).update;
          meta.description = "Rewrite the golden render outputs in tests/golden/ from the current code";
        };
        generate-docs = {
          type = "app";
          program = lib.getExe (referenceDocs pkgs).app;
          meta.description = "Regenerate the reference pages in docs/reference/generated/";
        };
        crd2nix = {
          type = "app";
          program = lib.getExe (import ./generator { inherit pkgs lib; }).crd2nix;
          meta.description = "Convert CRD YAML into a Nix file usable without import-from-derivation";
        };
      });

      checks = forAllSystems (
        pkgs:
        import ./tests {
          inherit pkgs lib;
          nxube = self.lib;
          src = self;
          nixpkgsSrc = nixpkgs;
        }
        // {
          docs-reference = (referenceDocs pkgs).check;
        }
      );

      formatter = forAllSystems (pkgs: pkgs.nixfmt-rfc-style);
    };
}
