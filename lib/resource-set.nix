# Shared by releases and packages: `crds`, `manifests` and typed `resources`,
# rendered into located items for the release-level identity check.
{ lib, registry }:
{
  loaded, # schema tree for the selected Kubernetes minor
  builtinRegistry, # registry of built-in kinds for that minor
  namespace, # default namespace for namespaced resources
  context, # for error messages, e.g. "release `demo'"
  prefix ? [ ], # option path prefix for locations, e.g. [ "instances" "web" ]
}:
{ config, options, ... }:
let
  inherit (lib) types mkOption;

  # Registered CRDs, keyed by `<plural>.<group>`. The same CRD may be
  # registered twice; different CRDs with one name may not.
  crdRegistry = lib.mapAttrs (
    name: ds:
    if lib.all (d: d == builtins.head ds) ds then
      builtins.head ds
    else
      throw "nxube: ${context}: CRD `${name}' is registered more than once with different definitions"
  ) (lib.groupBy (d: d.name) config.crds);

  reg = builtinRegistry // crdRegistry;

  # Raw manifests become ordinary resource definitions, so they are validated
  # by the same types. Key: `<namespace>/<name>`, or `<name>` without a
  # namespace (then the default namespace applies).
  manifestKey =
    m:
    let
      name =
        m.metadata.name
          or (throw "nxube: ${context}: a manifest of kind `${m.kind or "?"}' has no metadata.name");
    in
    if (m.metadata.namespace or null) != null then "${m.metadata.namespace}/${name}" else name;

  manifestOption =
    m:
    let
      o = registry.optionFor reg m;
    in
    if o == null then
      throw "nxube: ${context}: manifest ${m.kind or "<no kind>"} `${m.metadata.name or "?"}' (apiVersion `${m.apiVersion or "<none>"}') is not a kind known to Kubernetes ${lib.versions.majorMinor (lib.removePrefix "v" loaded.meta.kubernetesVersion)} or a registered CRD"
    else
      o;

  fromManifest = lib.listToAttrs (
    map (m: lib.nameValuePair "${manifestOption m}|${manifestKey m}" true) config.manifests
  );

  location =
    i:
    let
      path = lib.showOption (
        prefix
        ++ [
          "resources"
          i.option
          i.key
        ]
      );
      files =
        if fromManifest ? "${i.option}|${i.key}" then
          map (f: "manifests in ${f}") options.manifests.files
        else
          config.resources._files.${i.option}.${i.key} or [ ];
    in
    "${path}${lib.optionalString (files != [ ]) " (${lib.concatStringsSep ", " files})"}";
in
{
  options = {
    crds = mkOption {
      type = types.listOf types.raw;
      default = [ ];
      apply = lib.flatten;
      description = ''
        Custom resource kinds available here, from `lib.crd.fromJSON`, `fromNix`,
        `fromYAML`, `untyped` or `declare`. Registering a CRD types its resources;
        it does not install the CRD.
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
      type = types.submodule (registry.resourcesModule {
        inherit loaded namespace;
        registry = reg;
      });
      default = { };
      description = "Typed Kubernetes resources: `resources.<plural>.<name>`.";
    };
    assertions = mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            assertion = mkOption {
              type = types.bool;
              description = "Must be true.";
            };
            message = mkOption {
              type = types.str;
              description = "Shown when the assertion is false.";
            };
          };
        }
      );
      default = [ ];
      description = "Evaluation-time checks: `[ { assertion = cfg.replicas >= 2; message = \"...\"; } ]`.";
    };
    extraImages = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "quay.io/example/operator-worker:1.2" ];
      description = ''
        Images not in any rendered pod template but pulled at run time, such as
        images an operator starts. Listed in the image inventory, after the
        release's image rewrites.
      '';
    };
    warnings = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Messages printed as evaluation warnings.";
    };
    items = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "Rendered resources with their locations: [ { option, key, manifest, location } ].";
    };
  };

  config = {
    resources = lib.mkMerge (map (m: { ${manifestOption m}.${manifestKey m} = m; }) config.manifests);
    items = map (i: i // { location = location i; }) (registry.renderItems reg config.resources);
  };
}
