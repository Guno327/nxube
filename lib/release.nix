# The release module (design D4). Grows with packages, profiles and phases in
# later tasks; for now: identity, schema version and typed resources.
{
  lib,
  schemas,
  registries,
  registry,
  profiles,
}:
{ config, ... }:
let
  inherit (lib) types mkOption;

  # Schema version = major.minor of the profile's Kubernetes version.
  minor =
    let
      v = config.profile.kubernetesVersion;
      m = builtins.match "v?([0-9]+)\\.([0-9]+)(\\..*)?" v;
    in
    if m == null then
      throw "nxube: release `${config.name}': cannot parse Kubernetes version `${v}' of profile `${config.profile.name}' (expected e.g. \"1.36.6\")"
    else
      "${builtins.elemAt m 0}.${builtins.elemAt m 1}";

  unsupported = throw "nxube: release `${config.name}': Kubernetes ${minor} (from profile `${config.profile.name}') has no shipped schemas; supported: ${lib.concatStringsSep ", " (builtins.attrNames schemas)}";
  loaded = schemas.${minor} or unsupported;
  builtinRegistry = registries.${minor} or unsupported;

  # Registered CRDs, keyed by `<plural>.<group>`. The same CRD may be
  # registered twice (e.g. by two packages); different CRDs with one name may not.
  crdRegistry = lib.mapAttrs (
    name: ds:
    if lib.all (d: d == builtins.head ds) ds then
      builtins.head ds
    else
      throw "nxube: release `${config.name}': CRD `${name}' is registered more than once with different definitions"
  ) (lib.groupBy (d: d.name) config.crds);

  reg = builtinRegistry // crdRegistry;

  defaultProfile = profiles.canonical-k8s;
in
{
  options = {
    name = mkOption {
      type = types.str;
      description = "Release name.";
    };
    namespace = mkOption {
      type = types.str;
      default = "default";
      description = "Namespace for namespaced resources that do not set one.";
    };
    profile = mkOption {
      description = ''
        Target cluster profile. Its Kubernetes major.minor selects the schemas
        that validate this release. Defaults to `profiles.canonical-k8s`.
      '';
      default = { };
      type = types.submodule {
        options = {
          name = mkOption {
            type = types.str;
            default = defaultProfile.name;
          };
          kubernetesVersion = mkOption {
            type = types.str;
            default = defaultProfile.kubernetesVersion;
            description = "Kubernetes version of the target cluster, e.g. \"1.36.6\".";
          };
          context = mkOption {
            type = types.nullOr types.str;
            default = defaultProfile.context;
            description = "Default kubeconfig context of the target cluster.";
          };
          apiResources = mkOption {
            type = types.listOf types.str;
            default = defaultProfile.apiResources;
            description = "API group/versions served by the target cluster.";
          };
        };
      };
    };
    kubernetesMinor = mkOption {
      type = types.str;
      readOnly = true;
      internal = true;
      description = "Kubernetes major.minor selected from the profile.";
    };
    crds = mkOption {
      type = types.listOf types.raw;
      default = [ ];
      apply = lib.flatten;
      description = ''
        Custom resource kinds available to this release, from `lib.crd.fromJSON`,
        `fromNix`, `fromYAML`, `untyped` or `declare`. Registering a CRD types its
        resources; it does not install the CRD.
      '';
    };
    resources = mkOption {
      type = types.submodule (
        registry.resourcesModule {
          inherit loaded;
          registry = reg;
          inherit (config) namespace;
        }
      );
      default = { };
      description = "Typed Kubernetes resources: `resources.<plural>.<name>`.";
    };
    rendered = mkOption {
      type = types.listOf types.attrs;
      readOnly = true;
      internal = true;
      description = "Rendered manifests.";
    };
  };

  config = {
    kubernetesMinor = minor;
    rendered = registry.render reg config.resources;
  };
}
