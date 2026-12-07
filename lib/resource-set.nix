# Shared by releases and packages: `crds`, `manifests` and typed `resources`,
# rendered into located items for the release-level identity check.
{
  lib,
  registry,
  schema,
}:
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

  # `manifests` as given (nested lists, `List` objects, nulls) -> a flat list.
  # `List` items are expanded the same way, so a `List` inside a `List` is
  # flattened too, as kubectl does.
  expandManifests =
    ms:
    lib.concatMap (
      m:
      if m == null then
        [ ]
      else if (m.kind or null) == "List" then
        expandManifests (m.items or [ ])
      else
        [ m ]
    ) (lib.flatten ms);

  # Raw manifests become ordinary resource definitions, so they are validated
  # by the same types. Each is normalised to the namespace it renders in (the
  # default namespace if it sets none; none for cluster-scoped kinds) and keyed
  # `<namespace>/<name>` (`/<name>` for cluster-scoped kinds). Typed resources
  # are normally keyed by name alone, so a raw manifest does not share an
  # option path with one (unless a typed key is written `"<ns>/<name>"`): the
  # two are compared by the release identity check rather than merged by the
  # module system.
  manifestOption =
    m:
    let
      o = registry.optionFor reg m;
    in
    if o == null then
      throw "nxube: ${context}: manifest ${m.kind or "<no kind>"} `${m.metadata.name or "?"}' (apiVersion `${m.apiVersion or "<none>"}') is not a kind known to Kubernetes ${lib.versions.majorMinor (lib.removePrefix "v" loaded.meta.kubernetesVersion)} or a registered CRD"
    else
      o;

  rawManifests = map (
    m:
    let
      option = manifestOption m;
      name =
        m.metadata.name
          or (throw "nxube: ${context}: a manifest of kind `${m.kind or "?"}' has no metadata.name");
      ns = if reg.${option}.namespaced then m.metadata.namespace or null else null;
      namespace' = if ns == null then namespace else ns;
      metadata = builtins.removeAttrs m.metadata [ "namespace" ];
    in
    {
      inherit option;
      raw = m;
      key = "${if reg.${option}.namespaced then namespace' else ""}/${name}";
      manifest =
        m
        // {
          metadata = metadata // lib.optionalAttrs reg.${option}.namespaced { namespace = namespace'; };
        };
    }
  ) config.manifests;

  # The files whose `manifests` hold any of the raw manifests `ms`. Only used
  # for errors.
  manifestFiles =
    ms:
    let
      found = lib.unique (
        map (d: d.file) (
          lib.filter (
            d: lib.any (m: builtins.elem m ms) (expandManifests d.value)
          ) options.manifests.definitionsWithLocations
        )
      );
    in
    if found == [ ] then options.manifests.files else found;

  # Fields (top level, and one level into metadata) where two manifests differ.
  differingFields =
    a: b:
    lib.concatMap (
      k:
      if (a.${k} or null) == (b.${k} or null) then
        [ ]
      else if k == "metadata" then
        map (f: "metadata.${f}") (differingFields (a.metadata or { }) (b.metadata or { }))
      else
        [ k ]
    ) (lib.unique (lib.sort lib.lessThan (builtins.attrNames a ++ builtins.attrNames b)));

  # One manifest per option path: copies that render the same (compared
  # without null fields, as rendering drops them) collapse; differing ones
  # fail like any other duplicate resource, with one line per variant.
  manifestsByPath = lib.mapAttrs (
    _: g:
    let
      r = builtins.head g;
      stripped = map (x: x // { compared = schema.stripNulls x.manifest; }) g;
      variants = lib.unique (map (x: x.compared) stripped);
      first = builtins.head variants;
      line =
        i: v:
        let
          files = manifestFiles (map (x: x.raw) (lib.filter (x: x.compared == v) stripped));
          diff = lib.optionalString (i > 0) ": differs from variant 1 in ${lib.concatStringsSep ", " (differingFields first v)}";
        in
        "  - ${itemPath r} (manifests in ${lib.concatStringsSep ", " files}; variant ${toString (i + 1)}${diff})";
    in
    if builtins.length g == 1 || builtins.length variants == 1 then
      r
    else
      throw ''
        nxube: ${context}: duplicate resource ${r.manifest.kind} `${lib.removePrefix "/" r.key}' with conflicting contents, defined at:
        ${lib.concatStringsSep "\n" (lib.imap0 line variants)}''
  ) (lib.groupBy (r: "${r.option}|${r.key}") rawManifests);

  fromManifest = manifestsByPath;

  itemPath =
    i:
    lib.showOption (
      prefix
      ++ [
        "resources"
        i.option
        i.key
      ]
    );

  location =
    i:
    let
      path = itemPath i;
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
      apply = expandManifests;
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
    # Each raw manifest is defined from the files whose `manifests` list it,
    # so type errors name them.
    resources = lib.mkMerge (
      lib.mapAttrsToList (
        _: r:
        {
          ${r.option}.${r.key} = lib.mkDefinition {
            file = lib.concatStringsSep ", " (manifestFiles [ r.raw ]);
            value = r.manifest;
          };
        }
      ) manifestsByPath
    );
    items = map (
      i:
      i
      // {
        location = location i;
        # Only reachable with an explicit null: the name defaults to the
        # attribute name and the namespace to the default namespace otherwise.
        manifest =
          if !(i.manifest ? metadata.name) then
            throw "nxube: ${context}: ${location i} has no metadata.name (it is null or unset)"
          else if reg.${i.option}.namespaced && !(i.manifest.metadata ? namespace) then
            throw "nxube: ${context}: ${location i} has no metadata.namespace (it is null or unset), but ${i.manifest.kind} is namespaced"
          else
            i.manifest;
      }
    ) (registry.renderItems reg config.resources);
  };
}
