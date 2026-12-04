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
  # namespaces, those entries are keyed "<namespace>/<name>" instead.
  manifestsByKind =
    rendered:
    lib.mapAttrs (
      _: ms:
      let
        counts = lib.foldl' (acc: m: acc // { ${m.metadata.name} = (acc.${m.metadata.name} or 0) + 1; }) { } ms;
        key = m: if counts.${m.metadata.name} > 1 then "${m.metadata.namespace or ""}/${m.metadata.name}" else m.metadata.name;
      in
      lib.listToAttrs (map (m: lib.nameValuePair (key m) m) ms)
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
          name = r.config.name;
          inherit (r) config;
        };
    in
    {
      packages = perSystem (pkgs: lib.mapAttrs (render pkgs) evaluated);

      # Building the render forces evaluation, types, assertions and the
      # identity checks of every release.
      checks = perSystem (pkgs: lib.mapAttrs (render pkgs) evaluated);

      # Deploy apps arrive with the cluster-deployment capability.
      apps = perSystem (_: { });

      legacyPackages = perSystem (pkgs: {
        nxube.releases = evaluated;
        docs = lib.mapAttrs (_: self.packageDocs { inherit pkgs; }) packages;
      });
    };
}
