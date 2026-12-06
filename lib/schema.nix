# OpenAPI / JSON-schema -> Nix module-system types (design D2, D3).
#
# One converter serves both the committed Kubernetes schemas and user CRDs.
# Schemas are plain Nix data (as produced by builtins.fromJSON). Types are built
# lazily: a nested object's options are only computed when a value is defined
# for it, and `$ref`s are resolved through `resolve` on demand.
{ lib }:
let
  inherit (lib) types mkOption;

  # Any JSON value, used for preserve-unknown-fields, untyped objects and
  # recursion cut-offs.
  json = types.anything // {
    name = "json";
    description = "JSON value";
  };

  intOrString = types.either types.int types.str // {
    name = "intOrString";
    description = "integer or string";
  };

  quantity = types.oneOf [
    types.str
    types.int
    types.float
  ] // {
    name = "quantity";
    description = "Kubernetes quantity (string or number, e.g. \"500m\", \"1Gi\", 2)";
  };

  # Definitions whose generic OpenAPI shape is wrong or too weak for Nix users.
  special = {
    "io.k8s.apimachinery.pkg.util.intstr.IntOrString" = intOrString;
    "io.k8s.apimachinery.pkg.api.resource.Quantity" = quantity;
    "io.k8s.apimachinery.pkg.apis.meta.v1.Time" = types.str;
    "io.k8s.apimachinery.pkg.apis.meta.v1.MicroTime" = types.str;
    "io.k8s.apimachinery.pkg.runtime.RawExtension" = json;
    "io.k8s.apiextensions-apiserver.pkg.apis.apiextensions.v1.JSON" = json;
  };

  # A required option must fail when unset. Submodule and list types have an
  # `emptyValue` ({} / []) that the module system would use instead;
  # `emptyValue = { }` means "no value". The module system rebuilds submodule
  # types through `substSubModules`, so the override is carried through it.
  # `functor` / `typeMerge` still describe the original type; that is fine
  # because each schema option is declared exactly once, so types are never
  # merged.
  noEmptyValue =
    t:
    t
    // {
      emptyValue = { };
      substSubModules =
        m:
        let
          t' = t.substSubModules m;
        in
        if t' == null then null else noEmptyValue t';
    };

  refName = ref: lib.last (lib.splitString "/" ref);

  # Convert a schema to a type.
  #   resolve:  definition name -> schema (for `$ref`)
  #   maxDepth: `$ref` nesting limit; deeper or cyclic references become `json`
  toType =
    {
      resolve ? (name: throw "nxube: schema reference `${name}' cannot be resolved"),
      maxDepth ? 32,
    }:
    let
      go =
        seen: depth: s:
        let
          base = convert seen depth s;
        in
        if s.nullable or false then types.nullOr base else base;

      convert =
        seen: depth: s:
        if s ? "$ref" then
          let
            name = refName s."$ref";
          in
          if special ? ${name} then
            special.${name}
          else if builtins.elem name seen || depth >= maxDepth then
            json
          else
            go (seen ++ [ name ]) (depth + 1) (resolve name)
        else if s."x-kubernetes-int-or-string" or false then
          intOrString
        else if s ? enum then
          types.enum s.enum
        else
          let
            t =
              s.type or (
                if s ? properties then
                  "object"
                else if s ? items then
                  "array"
                else
                  null
              );
            preserve = s."x-kubernetes-preserve-unknown-fields" or false;
          in
          if t == "object" then
            if s ? properties then
              submoduleFor seen depth (embedded s) preserve
            else if preserve then
              json
            else if builtins.isAttrs (s.additionalProperties or null) then
              types.attrsOf (go seen depth s.additionalProperties)
            else
              # `additionalProperties: true` or an object with no shape at all.
              types.attrsOf json
          else if t == "array" then
            types.listOf (go seen depth (s.items or { }))
          else if t == "string" then
            if (s.format or "") == "int-or-string" then intOrString else types.str
          else if t == "integer" then
            types.int
          else if t == "number" then
            types.either types.int types.float
          else if t == "boolean" then
            types.bool
          else
            # allOf / oneOf / anyOf / missing type: accept any JSON value.
            json;

      # `x-kubernetes-embedded-resource` objects implicitly allow apiVersion,
      # kind and metadata, as Kubernetes does. As in crd.nix normalise, these
      # identity fields are always typed (metadata as ObjectMeta), whatever the
      # schema declares for them. This applies only to objects with
      # `properties`; an embedded object with only
      # `x-kubernetes-preserve-unknown-fields` stays untyped `json`.
      embedded =
        s:
        if s."x-kubernetes-embedded-resource" or false then
          s
          // {
            properties = s.properties // {
              apiVersion.type = "string";
              kind.type = "string";
              metadata."$ref" = "#/definitions/io.k8s.apimachinery.pkg.apis.meta.v1.ObjectMeta";
            };
          }
        else
          s;

      submoduleFor =
        seen: depth: s: preserve:
        let
          required = s.required or [ ];
        in
        types.submodule (
          lib.optionalAttrs preserve { freeformType = types.attrsOf json; }
          // {
          options = lib.mapAttrs (
            name: prop:
            let
              t = go seen depth prop;
              # A field with a schema `default` may be omitted: the API server
              # applies the default before it checks required fields.
              isRequired = builtins.elem name required && !(prop ? default);
            in
            mkOption (
              {
                type = if isRequired then noEmptyValue t else types.nullOr t;
              }
              // lib.optionalAttrs (prop ? description) { inherit (prop) description; }
              // lib.optionalAttrs (!isRequired) { default = null; }
            )
          ) s.properties;
        });
    in
    go [ ] 0;

  # Remove null-valued attributes recursively (optional fields default to null
  # and must not be rendered). Nulls inside lists are kept.
  stripNulls =
    v:
    if builtins.isAttrs v then
      lib.mapAttrs (_: stripNulls) (lib.filterAttrs (_: x: x != null) v)
    else if builtins.isList v then
      map stripNulls v
    else
      v;
  # Load a generated schema tree (schemas/k8s-<minor>/). Definitions are an
  # attrset of lazy thunks: each file is parsed at most once, and only when
  # something references it.
  load =
    dir:
    let
      names = map (lib.removeSuffix ".json") (builtins.attrNames (builtins.readDir (dir + "/defs")));
      definitions = lib.genAttrs names (n: builtins.fromJSON (builtins.readFile (dir + "/defs/${n}.json")));
    in
    {
      inherit definitions;
      meta = builtins.fromJSON (builtins.readFile (dir + "/meta.json"));
      kinds = builtins.fromJSON (builtins.readFile (dir + "/kinds.json"));
      resolve =
        name: definitions.${name} or (throw "nxube: no schema definition `${name}' in ${toString dir}");
    };
in
{
  inherit
    load
    toType
    stripNulls
    json
    intOrString
    quantity
    ;
}
