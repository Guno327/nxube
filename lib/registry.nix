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
      # The apiVersion the definitions ask for, merged as the module system
      # would merge it (mkIf, mkOverride and mkDefault wrappers included), or
      # null when no definition sets it.
      requestedApiVersion =
        loc: defs:
        let
          avDefs = lib.concatMap (
            d:
            lib.optional (builtins.isAttrs d.value && d.value ? apiVersion) {
              inherit (d) file;
              value = d.value.apiVersion;
            }
          ) defs;
        in
        if avDefs == [ ] then
          null
        else
          (lib.modules.mergeDefinitions (loc ++ [ "apiVersion" ]) types.str avDefs).optionalValue.value or null;
      # The identity's `metadata` is defined at the priority that wins the
      # merge of the definitions' `metadata`, so a `metadata = mkDefault { ... }`
      # or `mkForce { ... }` is merged with the name and namespace defaults
      # instead of losing to them or discarding them. Plain definitions (the
      # common case) keep the normal priority without merging anything.
      metadataPriority =
        loc: defs:
        let
          mdDefs = lib.concatMap (
            d:
            lib.optional (builtins.isAttrs d.value && d.value ? metadata) {
              inherit (d) file;
              value = d.value.metadata;
            }
          ) defs;
        in
        # null: the identity stays a plain definition. That is the case without
        # a wrapped definition, and when the winning priority is that of an
        # option default (1500, e.g. every definition is `mkIf false`) or
        # lower: the identity must still beat ObjectMeta's own default null.
        if lib.any (d: builtins.isAttrs d.value && d.value ? _type) mdDefs then
          let
            p = (lib.modules.mergeDefinitions (loc ++ [ "metadata" ]) types.raw mdDefs).defsFinal'.highestPrio;
          in
          if p < (lib.mkOptionDefault null).priority then p else null
        else
          null;
      # `kind` comes from the option. A plain different value conflicts with
      # the identity; a priority wrapper (mkForce) could win, so it is checked.
      checkKind =
        loc: defs: value:
        let
          kindFiles = lib.concatMap (
            d: lib.optional (builtins.isAttrs d.value && d.value ? kind && builtins.isAttrs d.value.kind) d.file
          ) defs;
        in
        if kindFiles == [ ] || value.kind == entry.kind then
          value
        else
          throw "nxube: `${lib.showOption loc}': kind `${if value.kind == null then "null" else value.kind}' does not match the option's kind ${entry.kind} (set in ${lib.concatStringsSep ", " (lib.unique kindFiles)}); kind cannot be overridden${lib.optionalString (value.kind != null) ", use the option for ${value.kind} instead"}";
    in
    lib.mkOptionType {
      name = "kubernetesResource";
      description = "Kubernetes ${entry.kind}";
      check = builtins.isAttrs;
      merge =
        loc: defs:
        let
          requested = requestedApiVersion loc defs;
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
                let
                  defaults = {
                    name = lib.mkDefault (lib.last loc);
                  }
                  // lib.optionalAttrs (entry.namespaced && namespace != null) {
                    namespace = lib.mkDefault namespace;
                  };
                  priority = metadataPriority loc defs;
                in
                if priority == null then defaults else lib.mkOverride priority defaults;
            };
          };
        in
        # `{ file, value }` only: definitions from lib.mkDefinition (raw
        # manifests) also carry `_type`, which submodule merging rejects.
        checkKind loc defs (
          (typeFor checkedVersion).merge loc (map (d: { inherit (d) file value; }) defs ++ [ identity ])
        );
      getSubOptions = prefix: (typeFor entry.versions.${entry.preferred}).getSubOptions prefix;
    };

  # Attribute names a module definition sets, looking through mkIf / mkMerge /
  # mkOverride / mkOrder wrappers.
  definedKeys =
    v:
    let
      t = v._type or null;
    in
    if !builtins.isAttrs v then
      [ ]
    else if t == "if" then
      (if v.condition then definedKeys v.content else [ ])
    else if t == "merge" then
      lib.concatMap definedKeys v.contents
    else if t == "override" || t == "order" then
      definedKeys v.content
    else
      builtins.attrNames v;

  # Module declaring one `attrsOf <resource>` option per registered kind,
  # plus `_files`: for each kind and key, the files that define it (used to
  # name both locations of a duplicate resource).
  resourcesModule =
    {
      loaded,
      registry,
      namespace,
    }:
    { options, ... }:
    {
      options =
        lib.mapAttrs (
          _: entry:
          mkOption {
            type = types.attrsOf (resourceType { inherit loaded entry namespace; });
            default = { };
            description = "${entry.kind} resources (${entry.preferredApiVersion}), keyed by metadata.name.";
          }
        ) registry
        // {
          _files = mkOption {
            type = types.raw;
            internal = true;
            readOnly = true;
          };
        };

      config._files = lib.mapAttrs (
        name: _:
        lib.foldl' (
          acc: d:
          lib.foldl' (a: k: a // { ${k} = lib.unique ((a.${k} or [ ]) ++ [ d.file ]); }) acc (definedKeys d.value)
        ) { } options.${name}.definitionsWithLocations
      ) registry;
    };

  # Evaluated `resources` -> list of { option, key, manifest } (nulls
  # stripped, namespace removed from cluster-scoped kinds).
  renderItems =
    registry: resources:
    lib.concatLists (
      lib.mapAttrsToList (
        option: instances:
        lib.mapAttrsToList (
          key: value:
          let
            manifest = schema.stripNulls (builtins.fromJSON (builtins.toJSON value));
          in
          {
            inherit option key;
            manifest =
              if registry.${option}.namespaced then
                manifest
              else
                manifest // { metadata = builtins.removeAttrs (manifest.metadata or { }) [ "namespace" ]; };
          }
        ) instances
      ) (builtins.removeAttrs resources [ "_module" "_files" ])
    );

  # Option name for a manifest's apiVersion + kind, or null.
  optionFor =
    registry:
    let
      index = lib.foldl' (
        acc: name:
        let
          e = registry.${name};
        in
        lib.foldl' (a: av: a // { "${av}|${e.kind}" = name; }) acc (builtins.attrNames e.apiVersions)
      ) { } (builtins.attrNames registry);
    in
    m: index."${m.apiVersion or ""}|${m.kind or ""}" or null;
in
{
  inherit
    build
    resourcesModule
    renderItems
    optionFor
    versionKey
    ;
}
