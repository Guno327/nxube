# Release-wide transforms (design D10, task 3.12): common labels and
# annotations, and container image rewrites. Applied to every rendered resource
# after instances are lifted, so they work for packages that expose no values.
{ lib }:
rec {
  # Pod templates of built-in workload kinds. Custom resources are left alone:
  # their `spec.template` can mean anything.
  templatePaths =
    m:
    let
      inherit (m) apiVersion kind;
    in
    if apiVersion == "apps/v1" && builtins.elem kind [ "Deployment" "StatefulSet" "DaemonSet" "ReplicaSet" ] then
      [ [ "spec" "template" ] ]
    else if apiVersion == "batch/v1" && kind == "Job" then
      [ [ "spec" "template" ] ]
    else if apiVersion == "batch/v1" && kind == "CronJob" then
      [ [ "spec" "jobTemplate" "spec" "template" ] ]
    else if apiVersion == "v1" && kind == "ReplicationController" then
      [ [ "spec" "template" ] ]
    else if apiVersion == "v1" && kind == "PodTemplate" then
      [ [ "template" ] ]
    else
      [ ];

  podSpecPaths =
    m:
    if m.apiVersion == "v1" && m.kind == "Pod" then
      [ [ "spec" ] ]
    else
      map (p: p ++ [ "spec" ]) (templatePaths m);

  # Apply f to the attrset at path, if it exists.
  updateAt =
    path: f: x:
    if path == [ ] then
      f x
    else
      let
        k = builtins.head path;
      in
      if x ? ${k} && builtins.isAttrs x.${k} then x // { ${k} = updateAt (builtins.tail path) f x.${k}; } else x;

  # Merge into metadata.<field>; the release-wide values win.
  addMeta =
    field: values: obj:
    if values == { } then
      obj
    else
      obj
      // {
        metadata = (obj.metadata or { }) // {
          ${field} = (obj.metadata.${field} or { }) // values;
        };
      };

  # In start order.
  containerFields = [
    "initContainers"
    "containers"
    "ephemeralContainers"
  ];

  # --- Images ---------------------------------------------------------------

  # Docker Hub's other host names; images on them are the same as on docker.io.
  dockerHubAliases = [
    "index.docker.io"
    "registry-1.docker.io"
  ];
  normaliseRegistry = r: if builtins.elem r dockerHubAliases then "docker.io" else r;

  # "redis:7.4" -> { registry = "docker.io"; path = "library/redis"; tag = "7.4"; digest = null; }
  # Docker Hub names are normalised as Docker does ("docker.io/redis" and
  # "index.docker.io/library/redis" are both "docker.io/library/redis"); nxube
  # also treats registry-1.docker.io, Docker Hub's pull endpoint, as docker.io.
  parseImage =
    image:
    let
      atParts = lib.splitString "@" image;
      digest = if builtins.length atParts > 1 then lib.last atParts else null;
      nameTag = builtins.head atParts;
      m = builtins.match "(.*/)?([^/:]+)(:([^/:]+))?" nameTag;
      repo = if m == null then nameTag else "${toString (builtins.elemAt m 0)}${builtins.elemAt m 1}";
      tag = if m == null then null else builtins.elemAt m 3;
      parts = lib.splitString "/" repo;
      first = builtins.head parts;
      # As Docker and containerd: repository paths are lower case, so a first
      # component with upper-case letters is a registry host.
      hasRegistry =
        builtins.length parts > 1
        && (lib.hasInfix "." first || lib.hasInfix ":" first || first == "localhost" || lib.toLower first != first);
      registry = if hasRegistry then normaliseRegistry first else "docker.io";
      rest = if hasRegistry then lib.concatStringsSep "/" (builtins.tail parts) else repo;
    in
    {
      inherit registry;
      path = if registry == "docker.io" && !lib.hasInfix "/" rest then "library/${rest}" else rest;
      inherit tag digest;
    };

  formatImage =
    p:
    "${p.registry}/${p.path}"
    + lib.optionalString (p.tag != null) ":${p.tag}"
    + lib.optionalString (p.digest != null) "@${p.digest}";

  # Normalised name without tag or digest: "redis" -> "docker.io/library/redis".
  imageName =
    image:
    let
      p = parseImage image;
    in
    "${p.registry}/${p.path}";

  # Re-key `attrs` by `normalise`. Keys that normalise to the same name must
  # have the same value.
  byNormalisedName =
    option: normalise: attrs:
    lib.mapAttrs (
      name: keys:
      let
        values = lib.unique (map (k: attrs.${k}) keys);
      in
      if builtins.length values > 1 then
        throw "${option}: keys ${
          lib.concatMapStringsSep " and " (k: "`${k}'") keys
        } both mean `${name}' but have different values"
      else
        builtins.head values
    ) (builtins.groupBy normalise (builtins.attrNames attrs));

  # Replacements match the original (normalised) name; the registry map then
  # applies to the result. Unchanged images keep their original spelling.
  rewriteImage =
    { registries, replace }:
    let
      # Keys and newName are names only: their tag or digest would be
      # ignored, so either is an error.
      hasRef =
        image:
        let
          p = parseImage image;
        in
        p.tag != null || p.digest != null;
      checkReplace =
        k: r:
        if hasRef k then
          throw "images.replace: key `${k}' has a tag or digest; keys are image names without them (every tag matches): set the new tag with newTag or pin with digest"
        else if r.newName != null && hasRef r.newName then
          throw "images.replace.${lib.strings.escapeNixIdentifier k}.newName: `${r.newName}' has a tag or digest; set the tag with newTag or pin with digest instead"
        else
          true;
      replaceByName = builtins.seq (lib.all (k: checkReplace k replace.${k}) (builtins.attrNames replace)) (
        byNormalisedName "images.replace" imageName replace
      );
      registriesByName = byNormalisedName "images.registries" normaliseRegistry registries;
    in
    image:
    let
      p = parseImage image;
      r = replaceByName."${p.registry}/${p.path}" or null;
      replaced =
        if r == null then
          p
        else
          let
            n = if r.newName == null then p else parseImage r.newName;
          in
          {
            inherit (n) registry path;
            tag =
              if r.digest != null then
                null
              else if r.newTag != null then
                r.newTag
              else
                p.tag;
            digest = if r.digest != null then r.digest else if r.newTag != null then null else p.digest;
          };
      mirrored = replaced // {
        registry = registriesByName.${replaced.registry} or replaced.registry;
      };
    in
    if r == null && !(registriesByName ? ${p.registry}) then image else formatImage mirrored;

  mapContainers =
    f: spec:
    spec
    // lib.genAttrs (lib.filter (c: builtins.isList (spec.${c} or null)) containerFields) (
      c: map (container: if container ? image then container // { image = f container.image; } else container) spec.${c}
    );

  # Every container image of a manifest (for the image inventory).
  images =
    m:
    lib.concatMap (
      path:
      let
        spec = lib.attrByPath path { } m;
      in
      lib.concatMap (c: map (x: x.image) (lib.filter (x: x ? image) (spec.${c} or [ ]))) containerFields
    ) (podSpecPaths m);

  # --- Selectors -------------------------------------------------------------

  # Common labels that would change a pod template label used by the
  # workload's own label selector (the selector is never changed, so it would
  # no longer match the pods): `[ { key; value; selector; template; path; } ]`.
  selectorConflicts =
    commonLabels: m:
    lib.concatMap (
      path:
      let
        selectorPath =
          lib.init path ++ [ "selector" ] ++ lib.optional (m.kind != "ReplicationController") "matchLabels";
        selector = lib.attrByPath selectorPath { } m;
        labels = lib.attrByPath (path ++ [ "metadata" "labels" ]) { } m;
      in
      map
        (key: {
          inherit key;
          value = commonLabels.${key};
          selector = selector.${key};
          template = if builtins.isAttrs labels then labels.${key} or null else null;
          path = lib.concatStringsSep "." selectorPath;
        })
        (
          lib.filter (key: commonLabels ? ${key} && selector.${key} != commonLabels.${key}) (
            if builtins.isAttrs selector then builtins.attrNames selector else [ ]
          )
        )
    ) (if commonLabels == { } then [ ] else templatePaths m);

  # --- The pass -------------------------------------------------------------

  apply =
    {
      commonLabels,
      commonAnnotations,
      registries,
      replace,
    }:
    let
      rewrite = rewriteImage { inherit registries replace; };
      rewriteImages = registries != { } || replace != { };
    in
    m:
    let
      withMeta = addMeta "annotations" commonAnnotations (addMeta "labels" commonLabels m);
      # Labels also go on pod templates, never on selectors.
      withTemplates = lib.foldl' (
        acc: path: updateAt path (addMeta "labels" commonLabels) acc
      ) withMeta (if commonLabels == { } then [ ] else templatePaths m);
    in
    if !rewriteImages then
      withTemplates
    else
      lib.foldl' (acc: path: updateAt path (mapContainers rewrite) acc) withTemplates (podSpecPaths m);
}
