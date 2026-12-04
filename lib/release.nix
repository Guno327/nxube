# The release module (design D4). Grows with packages, profiles and phases in
# later tasks; for now: identity, schema version and typed resources.
{
  lib,
  schemas,
  registries,
  registry,
  profiles,
}:
{ config, options, ... }:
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

  # Raw manifests become ordinary resource definitions, so they are validated
  # by the same types. Key: `<namespace>/<name>`, or `<name>` without a
  # namespace (then the release namespace applies).
  manifestKey =
    m:
    let
      name =
        m.metadata.name
          or (throw "nxube: release `${config.name}': a manifest of kind `${m.kind or "?"}' has no metadata.name");
    in
    if (m.metadata.namespace or null) != null then "${m.metadata.namespace}/${name}" else name;

  manifestOption =
    m:
    let
      o = registry.optionFor reg m;
    in
    if o == null then
      throw "nxube: release `${config.name}': manifest ${m.kind or "<no kind>"} `${m.metadata.name or "?"}' (apiVersion `${m.apiVersion or "<none>"}') is not a kind known to Kubernetes ${minor} or a registered CRD"
    else
      o;

  manifestDefs = map (m: { ${manifestOption m}.${manifestKey m} = m; }) config.manifests;
  fromManifest = lib.listToAttrs (
    map (m: lib.nameValuePair "${manifestOption m}|${manifestKey m}" true) config.manifests
  );

  # Identity check (design D4): one resource per (group, kind, namespace,
  # name). Identical duplicates collapse to one; conflicting ones fail and
  # name every location.
  items = registry.renderItems reg config.resources;
  identityKey =
    m:
    let
      parts = lib.splitString "/" m.apiVersion;
      group = if builtins.length parts == 2 then builtins.head parts else "";
    in
    "${group}|${m.kind}|${m.metadata.namespace or ""}|${m.metadata.name}";
  byIdentity = lib.groupBy (i: identityKey i.manifest) items;

  location =
    i:
    let
      path = lib.showOption [
        "resources"
        i.option
        i.key
      ];
      files =
        if fromManifest ? "${i.option}|${i.key}" then
          map (f: "manifests in ${f}") options.manifests.files
        else
          config.resources._files.${i.option}.${i.key} or [ ];
    in
    "${path}${lib.optionalString (files != [ ]) " (${lib.concatStringsSep ", " files})"}";

  checkGroup =
    g:
    let
      first = builtins.head g;
      m = first.manifest;
    in
    if lib.all (i: i.manifest == m) g then
      true
    else
      throw ''
        nxube: release `${config.name}': duplicate resource ${m.kind} `${lib.optionalString (m.metadata ? namespace) "${m.metadata.namespace}/"}${m.metadata.name}' with conflicting contents, defined at:
        ${lib.concatMapStringsSep "\n" (i: "  - ${location i}") g}'';

  isFirst =
    i:
    let
      f = builtins.head byIdentity.${identityKey i.manifest};
    in
    f.option == i.option && f.key == i.key;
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
    manifests = mkOption {
      type = types.listOf types.raw;
      default = [ ];
      apply =
        ms:
        lib.concatMap (
          m:
          if m == null then
            [ ]
          else if (m.kind or null) == "List" then
            m.items or [ ]
          else
            [ m ]
        ) (lib.flatten ms);
      description = ''
        Raw Kubernetes manifests (attrsets, `List` objects, or the result of
        `lib.manifestsFromYAML`). Each is validated like a typed resource.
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
    resources = lib.mkMerge manifestDefs;
    rendered = map (i: i.manifest) (
      lib.filter (i: isFirst i && checkGroup byIdentity.${identityKey i.manifest}) items
    );
  };
}
