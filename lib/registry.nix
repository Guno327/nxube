# Kind registry and typed `resources.<name>.<instance>` options (design D1, D2).
{ lib, schema }:
let
  inherit (lib) types mkOption;

  # Kubernetes version priority: GA > beta > alpha, then higher numbers first.
  versionKey =
    v:
    let
      m = builtins.match "v([0-9]+)(alpha|beta)?([0-9]*)" v;
      stability = { "" = 3; beta = 2; alpha = 1; };
    in
    if m == null then
      [ 0 0 0 ]
    else
      [
        stability.${if builtins.elemAt m 1 == null then "" else builtins.elemAt m 1}
        (lib.toInt (builtins.elemAt m 0))
        (if builtins.elemAt m 2 == "" then 0 else lib.toInt (builtins.elemAt m 2))
      ];
  newer = a: b: lib.compareLists lib.compare (versionKey a) (versionKey b) > 0;

  apiVersionOf = group: version: if group == "" then version else "${group}/${version}";

  # Build the registry for one loaded schema tree:
  #   <option name> -> { group, kind, plural, namespaced, versions.<v>, preferred, apiVersions }
  # Option names: a plural used by one group is bare (`deployments`). When
  # several groups share a plural, the core group keeps the bare name and the
  # others are qualified as `<plural>.<group>` (`events.events.k8s.io`), the
  # same form CRDs use.
  build =
    loaded:
    let
      entries = builtins.attrValues loaded.kinds;
      groupsByPlural = lib.mapAttrs (_: es: lib.unique (map (e: e.group) es)) (
        lib.groupBy (e: e.plural) entries
      );
      nameFor =
        group: plural:
        let
          groups = groupsByPlural.${plural};
        in
        if group == "" || builtins.length groups == 1 then plural else "${plural}.${group}";
      byName = lib.groupBy (e: nameFor e.group e.plural) entries;
    in
    lib.mapAttrs (
      _: es:
      let
        first = builtins.head es;
        versions = lib.listToAttrs (map (e: lib.nameValuePair e.version e) es);
        preferred = lib.foldl' (best: v: if best == null || newer v best then v else best) null (
          builtins.attrNames versions
        );
      in
      {
        inherit (first) group kind plural namespaced;
        inherit versions preferred;
        apiVersions = lib.mapAttrs' (v: e: lib.nameValuePair (apiVersionOf e.group v) e) versions;
        preferredApiVersion = apiVersionOf first.group preferred;
      }
    ) byName;

  # The type of one resource. The schema is chosen from the resource's
  # `apiVersion` (default: the preferred version), and identity fields are
  # filled in: apiVersion, kind, metadata.name (from the attribute name) and,
  # for namespaced kinds, metadata.namespace (from the release, overridable).
  resourceType =
    {
      loaded,
      entry,
      namespace,
    }:
    let
      typeFor =
        e:
        schema.toType { inherit (loaded) resolve; } (
          e.schema or { "$ref" = "#/definitions/${e.definition}"; }
        );
      requestedApiVersion =
        defs:
        lib.findFirst (v: builtins.isString v) null (
          map (d: if builtins.isAttrs d.value then d.value.apiVersion or null else null) defs
        );
    in
    lib.mkOptionType {
      name = "kubernetesResource";
      description = "Kubernetes ${entry.kind}";
      check = builtins.isAttrs;
      merge =
        loc: defs:
        let
          requested = requestedApiVersion defs;
          apiVersion = if requested == null then entry.preferredApiVersion else requested;
          version =
            entry.versions.${lib.last (lib.splitString "/" apiVersion)} or null;
          checkedVersion =
            if entry.apiVersions ? ${apiVersion} then version else (throw "nxube: `${lib.showOption loc}': apiVersion `${apiVersion}' is not served for ${entry.kind} (served: ${lib.concatStringsSep ", " (builtins.attrNames entry.apiVersions)})");
          identity = {
            file = "<nxube resource identity>";
            value = {
              inherit apiVersion;
              inherit (entry) kind;
              metadata =
                { name = lib.mkDefault (lib.last loc); }
                // lib.optionalAttrs (entry.namespaced && namespace != null) {
                  namespace = lib.mkDefault namespace;
                };
            };
          };
        in
        (typeFor checkedVersion).merge loc (defs ++ [ identity ]);
      getSubOptions = prefix: (typeFor entry.versions.${entry.preferred}).getSubOptions prefix;
    };

  # Module declaring one `attrsOf <resource>` option per registered kind.
  resourcesModule =
    {
      loaded,
      registry,
      namespace,
    }:
    {
      options = lib.mapAttrs (
        _: entry:
        mkOption {
          type = types.attrsOf (resourceType { inherit loaded entry namespace; });
          default = { };
          description = "${entry.kind} resources (${entry.preferredApiVersion}), keyed by metadata.name.";
        }
      ) registry;
    };

  # Evaluated `resources` -> list of plain manifests (nulls stripped,
  # namespace removed from cluster-scoped kinds).
  render =
    registry: resources:
    lib.concatLists (
      lib.mapAttrsToList (
        name: instances:
        lib.mapAttrsToList (
          _: value:
          let
            manifest = schema.stripNulls (builtins.fromJSON (builtins.toJSON value));
          in
          if registry.${name}.namespaced then
            manifest
          else
            manifest // { metadata = builtins.removeAttrs (manifest.metadata or { }) [ "namespace" ]; }
        ) instances
      ) (builtins.removeAttrs resources [ "_module" ])
    );
in
{
  inherit
    build
    resourcesModule
    render
    versionKey
    ;
}
