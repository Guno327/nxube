# Custom resource definitions -> registry entries (design D3, task 2.6).
#
# A descriptor has the same shape as a built-in registry entry (see
# registry.nix), except that each version carries an inline `schema` instead
# of a `definition` name. Register descriptors with the release option `crds`;
# their kinds then appear as `resources."<plural>.<group>".<name>`.
#
# Pure paths: fromNix, fromJSON, untyped, declare.
# YAML (fromYAML, via lib.importYAML) needs `pkgs` and import-from-derivation.
{ lib, registry }:
let
  objectMetaRef."$ref" = "#/definitions/io.k8s.apimachinery.pkg.apis.meta.v1.ObjectMeta";

  # Identity fields are always typed, whatever the CRD declares for them.
  normalise =
    s:
    s
    // {
      type = "object";
      properties = (s.properties or { }) // {
        apiVersion.type = "string";
        kind.type = "string";
        metadata = objectMetaRef;
      };
    };

  untypedSchema = normalise {
    "x-kubernetes-preserve-unknown-fields" = true;
  };

  apiVersionOf = group: version: "${group}/${version}";

  mkDescriptor =
    {
      group,
      kind,
      plural,
      namespaced,
      versions, # attrset: version name -> schema
      preferred,
      manifest ? null,
    }:
    {
      _type = "nxube-crd";
      name = "${plural}.${group}";
      inherit
        group
        kind
        plural
        namespaced
        preferred
        manifest
        ;
      versions = lib.mapAttrs (v: schema: {
        inherit group kind plural namespaced schema;
        version = v;
      }) versions;
      apiVersions = lib.mapAttrs' (v: _: lib.nameValuePair (apiVersionOf group v) null) versions;
      preferredApiVersion = apiVersionOf group preferred;
    };

  newest =
    vs:
    lib.foldl' (
      best: v:
      if best == null || lib.compareLists lib.compare (registry.versionKey v) (registry.versionKey best) > 0 then v else best
    ) null vs;

  # A `List`'s documents; missing or null `items` mean none.
  listItems = l: if l.items or null == null then [ ] else l.items;

  # One CRD attrset, or a list of them (as written by crd2nix), or a `List`
  # (as printed by `kubectl get crd -o yaml`): lists return a list.
  fromNix =
    crd:
    if lib.isList crd then
      map fromNix1 crd
    else if (crd.kind or null) == "List" then
      map fromNix1 (listItems crd)
    else
      fromNix1 crd;

  fromNix1 =
    crd:
    if (crd.kind or null) != "CustomResourceDefinition" then
      throw "nxube: lib.crd.fromNix: expected a CustomResourceDefinition, got kind `${crd.kind or "<none>"}' (${crd.metadata.name or "unnamed"})"
    else
      let
        served = lib.filter (v: v.served or true) crd.spec.versions;
        storage = lib.findFirst (v: v.storage or false) null served;
      in
      mkDescriptor {
        inherit (crd.spec) group;
        inherit (crd.spec.names) kind plural;
        namespaced = (crd.spec.scope or "Namespaced") == "Namespaced";
        versions = lib.listToAttrs (
          map (
            v:
            lib.nameValuePair v.name (
              if v ? schema.openAPIV3Schema then normalise v.schema.openAPIV3Schema else untypedSchema
            )
          ) served
        );
        preferred = if storage != null then storage.name else newest (map (v: v.name) served);
        manifest = crd;
      };

  # A file holding one CRD, or a `List` of CRDs (returns a list then).
  fromJSON =
    path:
    let
      doc = builtins.fromJSON (builtins.readFile path);
    in
    fromNix doc;
  # Keep a CRD's kinds but accept any content: identity and metadata stay
  # typed, everything else is unchecked. For huge or recursive schemas.
  untyped =
    d:
    if lib.isList d then
      map untyped d
    else
      d // { versions = lib.mapAttrs (_: v: v // { schema = untypedSchema; }) d.versions; };
in
{
  inherit fromNix fromJSON untyped;


  # Declare an untyped kind without a CRD document.
  declare =
    {
      group,
      kind,
      plural,
      versions,
      namespaced ? true,
    }:
    mkDescriptor {
      inherit group kind plural namespaced;
      versions = lib.genAttrs versions (_: untypedSchema);
      preferred = newest versions;
    };

  # CRDs from a YAML file (one or more documents). Uses import-from-derivation:
  # not available with --no-allow-import-from-derivation; vendor the CRD with
  # `nix run github:Guno327/nxube#crd2nix` to avoid it.
  fromYAML =
    { pkgs }:
    path:
    map fromNix1 (
      lib.filter (d: (d.kind or null) == "CustomResourceDefinition") (
        lib.concatMap (d: if (d.kind or null) == "List" then listItems d else [ d ]) (
          (import ./yaml.nix { inherit lib pkgs; }).importYAML path
        )
      )
    );
}
