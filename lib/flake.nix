# Flake entry points (design D5, task 4.3).
#
#   outputs = { nixpkgs, nxube, ... }: nxube.lib.mkFlake {
#     inherit nixpkgs;
#     releases.web = ./releases/web.nix;          # a module or a list of modules
#     packages.web-app = ./packages/web-app.nix;   # optional: values references
#   };
{ lib, self }:
rec {
  defaultSystems = [
    "x86_64-linux"
    "aarch64-linux"
    "aarch64-darwin"
  ];

  # Evaluate releases (system-independent). The attribute name is the default
  # release name. Each result has `config` (the module result), `rendered`,
  # `phased`, `namespaceManifest`, `notes`, `images`, `registries` and
  # `manifests.<Kind>.<name>`.
  mkReleases =
    releases:
    lib.mapAttrs (
      name: modules:
      let
        eval = self.evalRelease {
          modules = [ { name = lib.mkDefault name; } ] ++ lib.toList modules;
        };
        inherit (eval) config;
      in
      {
        inherit config;
        inherit (config) rendered phased namespaceManifest;
        notes = config.notesText;
        inherit (config.imageInventory) images registries;
        manifests = manifestsByKind config.rendered;
      }
    ) releases;

  # manifests.<Kind>.<name>; when one kind has the same name in several
  # namespaces, those entries are keyed "<namespace>/<name>" instead. Two
  # resources of one kind, namespace and name in different API groups would
  # share that key: the entry fails and names both apiVersions.
  manifestsByKind =
    rendered:
    lib.mapAttrs (
      kind: ms:
      let
        counts = lib.foldl' (acc: m: acc // { ${m.metadata.name} = (acc.${m.metadata.name} or 0) + 1; }) { } ms;
        key = m: if counts.${m.metadata.name} > 1 then "${m.metadata.namespace or ""}/${m.metadata.name}" else m.metadata.name;
      in
      lib.mapAttrs (
        k: g:
        if builtins.length g == 1 then
          builtins.head g
        else
          throw "nxube: manifests.${kind}.\"${k}\" is ambiguous: ${kind} `${k}' exists in ${lib.concatMapStringsSep " and " (m: m.apiVersion) g}; select it from `rendered' by apiVersion"
      ) (lib.groupBy key ms)
    ) (lib.groupBy (m: m.kind) rendered);

  mkFlake =
    {
      nixpkgs,
      releases ? { },
      packages ? { },
      systems ? defaultSystems,
    }:
    let
      evaluated = mkReleases releases;
      perSystem = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
      render =
        pkgs: name: r:
        self.renderRelease { inherit pkgs; } {
          inherit name;
          inherit (r) config;
        };
    in
    {
      packages = perSystem (pkgs: lib.mapAttrs (render pkgs) evaluated);

      # Building the render forces evaluation, types, assertions and the
      # identity checks of every release.
      checks = perSystem (pkgs: lib.mapAttrs (render pkgs) evaluated);

      # <release>-diff, -validate, -deploy, -test, -destroy. The same apps are
      # also reachable as `nix run .#<release>.deploy`.
      apps = perSystem (
        pkgs:
        let
          apps = import ./apps.nix { inherit lib pkgs; };
        in
        lib.concatMapAttrs (
          name: r:
          let
            drv = render pkgs name r;
          in
          lib.mapAttrs' (
            action: app:
            lib.nameValuePair "${name}-${action}" {
              type = "app";
              program = lib.getExe app;
              meta.description = "${apps.descriptions.${action}} (release ${name})";
            }
          ) (lib.getAttrs apps.actions drv)
        ) evaluated
      );

      legacyPackages = perSystem (pkgs: {
        nxube.releases = evaluated;
        docs = lib.mapAttrs (_: self.packageDocs { inherit pkgs; }) packages;
      });
    };
}
