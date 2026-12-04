# Entry point of the nxube library (`nxube.lib`).
# Must stay pure: it only receives nixpkgs' `lib`, never `pkgs`, so that
# evaluation needs no derivations (no IFD) on the common path.
{ lib }:
let
  schema = import ./schema.nix { inherit lib; };
  registry = import ./registry.nix { inherit lib schema; };

  # Shipped schema trees, keyed by Kubernetes minor ("1.36"). Lazy: a tree is
  # only loaded when a release selects it.
  schemas = lib.mapAttrs' (dir: _: lib.nameValuePair (lib.removePrefix "k8s-" dir) (schema.load (../schemas + "/${dir}"))) (
    lib.filterAttrs (n: t: t == "directory" && lib.hasPrefix "k8s-" n) (builtins.readDir ../schemas)
  );
  registries = lib.mapAttrs (_: registry.build) schemas;
  crd = import ./crd.nix { inherit lib registry; };

  profiles = import ./profiles.nix;
  releaseModule = import ./release.nix { inherit lib schemas registries registry profiles; };
in
{
  version = "0.0.0";
  inherit schema schemas registries profiles releaseModule crd;

  # YAML documents of a file as a list (import-from-derivation, needs pkgs).
  importYAML = { pkgs }: (import ./yaml.nix { inherit lib pkgs; }).importYAML;

  # Raw manifests from a multi-document YAML file, for the release option
  # `manifests` (import-from-derivation, needs pkgs).
  manifestsFromYAML = { pkgs }: (import ./yaml.nix { inherit lib pkgs; }).importYAML;

  # Not a stable API; exposed for tests.
  internal = { inherit registry; };

  # Evaluate a release from modules. Returns the module-system result;
  # `.config.rendered` is the list of manifests.
  evalRelease =
    { modules }:
    lib.evalModules {
      modules = [ releaseModule ] ++ modules;
    };
}
