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
  resourceSet = import ./resource-set.nix { inherit lib registry schema; };
  labels = import ./labels.nix { inherit lib; };
  phases = import ./phases.nix { inherit lib; };
  secrets = import ./secrets.nix { inherit lib; };
  docs = import ./docs.nix { inherit lib; };
  transforms = import ./transforms.nix { inherit lib; };
  package = import ./package.nix { inherit lib resourceSet labels; };
  flake = import ./flake.nix { inherit lib self; };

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
  # Version of the nxube library.
  version = "0.0.0";

  # OpenAPI-to-module-type conversion used for the shipped schemas:
  # `schema.toType`, `schema.load` (a `schemas/k8s-<minor>/` tree) and the
  # special types `json`, `intOrString` and `quantity`.
  inherit schema;

  # Cluster profiles for the release option `profile` (design D8):
  # `profile = nxube.lib.profiles.canonical-k8s;`. Override fields with `//`.
  # Setting `profile.features` (or any key of it) replaces the whole feature
  # set; extend it instead: `features = profiles.canonical-k8s.features // { ingress = { ... }; }`.
  inherit profiles;

  # Custom resource definitions for the release option `crds`: `crd.fromJSON`,
  # `crd.fromNix`, `crd.fromYAML` (import-from-derivation), `crd.untyped` and
  # `crd.declare`.
  inherit crd;

  # Phase helpers: `phases.all` lists the phases in apply order; also the
  # annotation names, ordering and grouping used by the renderer.
  inherit phases;

  # Secret placeholder helpers behind `secretRef` (encoding, detection of
  # literal values). Use `secretRef` itself in packages.
  inherit secrets;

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

  # Loaded schema trees of the shipped Kubernetes minors, keyed "1.36".
  inherit (shipped) schemas;

  # Built-in kind registries (plural, kind, scope, versions) per Kubernetes minor.
  inherit (shipped) registries;

  # The release module itself, for use with `lib.evalModules` directly.
  # `evalRelease` adds this library as the module argument `nxube`.
  inherit (shipped) releaseModule;

  # Evaluate a release from modules: `nxube.lib.evalRelease { modules = [ ./release.nix ]; }`.
  # Returns the module-system result; `.config.rendered` is the list of
  # manifests and `.config.phased.<phase>` the manifests by phase.
  inherit (shipped) evalRelease;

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

  # Flake outputs (`packages`, `checks`, `apps`, `legacyPackages`) for a set of
  # releases, for every system:
  #   outputs = { nixpkgs, nxube, ... }: nxube.lib.mkFlake {
  #     inherit nixpkgs;
  #     releases.web = ./releases/web.nix;          # a module or a list of modules
  #     packages.web-app = ./packages/web-app.nix;   # optional: values references
  #   };
  inherit (flake) mkFlake;

  # Evaluate a set of releases without building anything (system-independent).
  # Each result has `config`, `rendered`, `phased`, `namespaceManifest`,
  # `notes`, `images`, `registries` and `manifests.<Kind>.<name>`. A name that
  # repeats within a kind (other namespaces) is keyed `<namespace>/<name>`; one
  # kind, namespace and name in two API groups fails on access: use `rendered`.
  inherit (flake) mkReleases;

  # Render an evaluated release to manifests:
  #   nxube.renderRelease { inherit pkgs; } { name = "web"; config = (nxube.evalRelease { ... }).config; }
  renderRelease =
    { pkgs }:
    import ./render.nix {
      inherit lib pkgs phases;
      apps = import ./apps.nix { inherit lib pkgs; };
    };

  # YAML documents of a file as a list (import-from-derivation, needs pkgs).
  # YAML is read as kubectl reads it: unquoted 0644 is octal, yes/no/on/off
  # are booleans.
  importYAML = { pkgs }: (import ./yaml.nix { inherit lib pkgs; }).importYAML;

  # Raw manifests from a multi-document YAML file, for the release option
  # `manifests` (import-from-derivation, needs pkgs), read as kubectl reads it.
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
