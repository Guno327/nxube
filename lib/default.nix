# Entry point of the nxube library (`nxube.lib`).
# Must stay pure: it only receives nixpkgs' `lib`, never `pkgs`, so that
# evaluation needs no derivations (no IFD) on the common path.
{ lib }:
lib.fix (
self:
let
  schema = import ./schema.nix { inherit lib; };
  registry = import ./registry.nix { inherit lib schema; };
  crd = import ./crd.nix { inherit lib registry; };
  profiles = import ./profiles.nix;
  resourceSet = import ./resource-set.nix { inherit lib registry; };
  labels = import ./labels.nix { inherit lib; };
  phases = import ./phases.nix { inherit lib; };
  secrets = import ./secrets.nix { inherit lib; };
  docs = import ./docs.nix { inherit lib; };
  transforms = import ./transforms.nix { inherit lib; };
  package = import ./package.nix { inherit lib resourceSet labels; };

  # Shipped schema trees, keyed by Kubernetes minor ("1.36"). Lazy: a tree is
  # only loaded when a release selects it.
  shippedSchemas = lib.mapAttrs' (
    dir: _: lib.nameValuePair (lib.removePrefix "k8s-" dir) (schema.load (../schemas + "/${dir}"))
  ) (lib.filterAttrs (n: t: t == "directory" && lib.hasPrefix "k8s-" n) (builtins.readDir ../schemas));

  # Release machinery for a given set of schema trees.
  withSchemas =
    schemas:
    let
      registries = lib.mapAttrs (_: registry.build) schemas;
      releaseModule = import ./release.nix {
        inherit
          lib
          schemas
          registries
          profiles
          resourceSet
          package
          labels
          phases
          secrets
          transforms
          ;
      };
    in
    {
      inherit schemas registries releaseModule;

      # Evaluate a release from modules. Returns the module-system result;
      # `.config.rendered` is the list of manifests. Modules receive this
      # library as the module argument `nxube`.
      evalRelease =
        { modules }:
        lib.evalModules {
          modules = [ releaseModule ] ++ modules;
          specialArgs.nxube = self;
        };
    };

  shipped = withSchemas shippedSchemas;
in
{
  version = "0.0.0";
  inherit
    schema
    profiles
    crd
    phases
    secrets
    ;

  # Deploy-time secret reference: `nxube.secretRef { file = "/run/secrets/db"; }`
  # or `{ env = "DB_PASSWORD"; }` (design D7).
  inherit (secrets) secretRef;

  # Pod template annotation hashing the content of ConfigMaps and Secrets, so a
  # content change rolls the pods (design D12):
  #   template.metadata.annotations = nxube.configChecksum [ config.resources.configmaps.settings ];
  # Secrets hold nxube.secretRef placeholders, so only a changed reference is
  # detected; a new value behind the same reference does not trigger a rollout.
  configChecksum =
    resources:
    let
      content = map (r: {
        kind = r.kind or null;
        name = r.metadata.name or null;
        data = r.data or null;
        binaryData = r.binaryData or null;
        stringData = r.stringData or null;
      }) (lib.toList resources);
    in
    {
      "nxube.dev/config-checksum" = builtins.hashString "sha256" (builtins.toJSON content);
    };

  # Phase annotations for a resource: `nxube.phase "pre-deploy" { weight = -5; }`.
  phase = phases.annotations;

  # Mark a resource as retained (design D14): never pruned, not deleted by
  # destroy. `resources.persistentvolumeclaims.data = lib.mkMerge [ nxube.retain { ... } ];`
  retain.metadata.annotations."nxube.dev/retain" = "true";
  inherit (shipped)
    schemas
    registries
    releaseModule
    evalRelease
    ;

  # Markdown reference of a package's values: every value with its type,
  # default and description (task 3.8).
  valuesDoc = docs.valuesDoc self.evalRelease;

  # The values reference as a file: `nxube.packageDocs { inherit pkgs; } ./my-package.nix`.
  packageDocs =
    { pkgs }:
    package:
    let
      md = self.valuesDoc package;
      name = (self.evalRelease {
        modules = [
          {
            name = "docs";
            instances.example = { inherit package; };
          }
        ];
      }).config.instanceEvals.example.config.package.name;
    in
    pkgs.writeText "${name}-values.md" md;

  # Flake outputs for a set of releases; see flake.nix in this directory.
  inherit (import ./flake.nix { inherit lib self; }) mkFlake mkReleases;

  # Render an evaluated release to manifests:
  #   nxube.renderRelease { inherit pkgs; } { name = "web"; config = (nxube.evalRelease { ... }).config; }
  renderRelease =
    { pkgs }:
    import ./render.nix {
      inherit lib pkgs phases;
      apps = import ./apps.nix { inherit lib pkgs; };
    };

  # YAML documents of a file as a list (import-from-derivation, needs pkgs).
  importYAML = { pkgs }: (import ./yaml.nix { inherit lib pkgs; }).importYAML;

  # Raw manifests from a multi-document YAML file, for the release option
  # `manifests` (import-from-derivation, needs pkgs).
  manifestsFromYAML = { pkgs }: (import ./yaml.nix { inherit lib pkgs; }).importYAML;

  # Not a stable API; exposed for tests.
  internal = {
    inherit
      registry
      withSchemas
      labels
      transforms
      ;
  };
}
)
