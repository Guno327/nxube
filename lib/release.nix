# The release module (design D4): identity, cluster profile, typed resources
# and package instances. Grows with phases and transforms in later tasks.
{
  lib,
  schemas,
  registries,
  profiles,
  resourceSet,
  package,
  labels,
  phases,
  secrets,
  transforms,
}:
{ config, nxube, ... }:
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

  defaultProfile = profiles.canonical-k8s;

  # What packages may read about their release.
  # API availability from the profile (design D8): entries are "group/version"
  # (whole API) or "group/version/Kind".
  apiResources = config.profile.apiResources ++ config.profile.extraApiResources;
  hasApi = gv: lib.any (e: e == gv || lib.hasPrefix "${gv}/" e) apiResources;
  hasKind = gv: kind: builtins.elem gv apiResources || builtins.elem "${gv}/${kind}" apiResources;

  releaseInfo = {
    inherit (config) name global;
    namespace = config.namespace.name;
    profile = config.profile // {
      inherit apiResources;
    };
    kubernetesMinor = minor;
    inherit hasApi hasKind;
  };

  instances = lib.mapAttrs (
    name: inst:
    package.evalInstance {
      inherit
        name
        inst
        loaded
        builtinRegistry
        nxube
        ;
      prefix = [
        "instances"
        name
      ];
      release = releaseInfo;
    }
  ) (lib.filterAttrs (_: inst: inst.enable) config.instances);

  # Every `global` key set on the release must be declared by some package
  # (instances and their dependencies), so typos fail. A key that only a
  # disabled instance or dependency declares is accepted too; those are
  # consulted only for keys the enabled packages do not declare.
  enabledGlobals = lib.unique (lib.concatMap (i: i.globals) (builtins.attrValues instances));
  disabledGlobals =
    lib.concatLists (
      lib.mapAttrsToList (
        name: inst:
        package.disabledGlobals {
          inherit
            name
            inst
            loaded
            builtinRegistry
            nxube
            ;
          prefix = [
            "instances"
            name
          ];
          release = releaseInfo;
          context = "release `${config.name}', instance `${name}'";
        }
      ) (lib.filterAttrs (_: inst: !inst.enable) config.instances)
    )
    ++ lib.concatMap (i: i.disabledGlobals) (builtins.attrValues instances);
  undeclaredByEnabled = lib.subtractLists enabledGlobals (builtins.attrNames config.global);
  undeclaredGlobals = lib.subtractLists disabledGlobals undeclaredByEnabled;
  declaredGlobals = lib.unique (enabledGlobals ++ disabledGlobals);
  checkedItems =
    if undeclaredByEnabled == [ ] || undeclaredGlobals == [ ] then
      items
    else
      throw "nxube: release `${config.name}': global value${lib.optionalString (builtins.length undeclaredGlobals > 1) "s"} ${lib.concatMapStringsSep ", " (n: "`${n}'") undeclaredGlobals} not declared by any package (declared: ${if declaredGlobals == [ ] then "none" else lib.concatStringsSep ", " declaredGlobals})";

  # Identity check (design D4): one resource per (group, kind, namespace,
  # name) across the release and all instances. Identical duplicates collapse
  # to one; conflicting ones fail and name every location.
  releaseLabels = labels.standard {
    instance = config.name;
    inherit (config) name version;
  };
  items =
    map (
      i: if config.standardLabels then i // { manifest = labels.apply releaseLabels i.manifest; } else i
    ) config.items
    ++ lib.concatMap (i: i.items) (builtins.attrValues instances);

  identityKey =
    m:
    let
      parts = lib.splitString "/" m.apiVersion;
      group = if builtins.length parts == 2 then builtins.head parts else "";
    in
    "${group}|${m.kind}|${m.metadata.namespace or ""}|${m.metadata.name}";

  byIdentity = lib.groupBy (i: identityKey i.manifest) items;

  checkGroup =
    g:
    let
      m = (builtins.head g).manifest;
    in
    if lib.all (i: i.manifest == m) g then
      true
    else
      throw ''
        nxube: release `${config.name}': duplicate resource ${m.kind} `${lib.optionalString (m.metadata ? namespace) "${m.metadata.namespace}/"}${m.metadata.name}' with conflicting contents, defined at:
        ${lib.concatMapStringsSep "\n" (i: "  - ${i.location}") g}'';

  isFirst = i: (builtins.head byIdentity.${identityKey i.manifest}).location == i.location;

  context = "release `${config.name}'";
  failedAssertions = map (a: a.message) (lib.filter (a: !a.assertion) config.assertions);
  warn = x: lib.foldr (w: lib.warn "nxube: ${context}: ${w}") x config.warnings;

  kept = lib.filter (i: isFirst i && checkGroup byIdentity.${identityKey i.manifest}) checkedItems;

  # Literal Secret data ends up world-readable in the store (design D7).
  literalSecrets = lib.concatMap (
    i:
    let
      keys = secrets.literalKeys i.manifest;
    in
    lib.optional (keys != [ ]) "Secret `${lib.optionalString (i.manifest.metadata ? namespace) "${i.manifest.metadata.namespace}/"}${i.manifest.metadata.name}' (${i.location}) has literal ${lib.concatStringsSep ", " keys}; the value will be world-readable in the Nix store. Use nxube.secretRef { file = \"/run/secrets/...\"; } or { env = \"NAME\"; } instead"
  ) kept;
  checkSecrets =
    x:
    if config.secrets.literal == "allow" || literalSecrets == [ ] then
      x
    else if config.secrets.literal == "error" then
      throw "nxube: ${context}: literal Secret data is not allowed (secrets.literal = \"error\"):\n${lib.concatMapStringsSep "\n" (m: "  - ${m}") literalSecrets}"
    else
      lib.foldr (m: lib.warn "nxube: ${context}: ${m}") x literalSecrets;

  ns = config.namespace;
  # Labelled with the owning release, so destroy only removes its own namespace.
  namespaceManifest =
    if !ns.create then
      null
    else
      {
        apiVersion = "v1";
        kind = "Namespace";
        metadata = {
          inherit (ns) name;
          labels =
            lib.optionalAttrs config.standardLabels releaseLabels
            // ns.labels
            // {
              "nxube.dev/release" = config.name;
            };
        }
        // lib.optionalAttrs (ns.annotations != { }) { inherit (ns) annotations; };
      };
  ownedNamespaceConflicts = lib.filter (
    i: i.manifest.kind == "Namespace" && i.manifest.metadata.name == ns.name
  ) kept;
  checkNamespace =
    x:
    if ns.create && ownedNamespaceConflicts != [ ] then
      throw "nxube: ${context}: Namespace `${ns.name}' is created by namespace.create and must not also be a resource (${(builtins.head ownedNamespaceConflicts).location}); set its labels and annotations with namespace.labels and namespace.annotations"
    else
      x;

  # nxube's own labels (the owned namespace's `nxube.dev/release`, which
  # destroy relies on) must not be overridden.
  reservedCommonLabels = lib.filter (lib.hasPrefix "nxube.dev/") (builtins.attrNames config.commonLabels);
  baseTransform =
    if reservedCommonLabels != [ ] then
      throw "nxube: ${context}: commonLabels.\"${builtins.head reservedCommonLabels}\": labels under nxube.dev/ are reserved for nxube"
    else
      transforms.apply {
        inherit (config) commonLabels commonAnnotations;
        inherit (config.images) registries replace;
      };
  # Common labels go on pod templates but never on selectors, so they must not
  # change a template label that the workload's selector uses.
  checkSelectors =
    i:
    let
      conflicts = transforms.selectorConflicts config.commonLabels i.manifest;
      c = builtins.head conflicts;
    in
    if conflicts == [ ] then
      i
    else
      throw "nxube: ${context}: ${i.location}: commonLabels.\"${c.key}\" = \"${c.value}\" would change pod template label `${c.key}'${
        lib.optionalString (c.template != null) " (\"${toString c.template}\")"
      } that ${i.manifest.kind} `${i.manifest.metadata.name}' selects with ${c.path}.\"${c.key}\" = \"${toString c.selector}\"; selectors are never changed, so it would no longer match its pods";
  # CRDs are retained unless the release turns that off or the CRD says so.
  transform =
    m:
    let
      t = baseTransform m;
    in
    if config.retainCRDs && t.kind == "CustomResourceDefinition" && !(t.metadata.annotations or { } ? "nxube.dev/retain") then
      t
      // {
        metadata = t.metadata // {
          annotations = (t.metadata.annotations or { }) // {
            "nxube.dev/retain" = "true";
          };
        };
      }
    else
      t;

  final =
    if failedAssertions != [ ] then
      throw "nxube: ${context}: assertion failed:\n${lib.concatMapStringsSep "\n" (m: "  - ${m}") failedAssertions}"
    else
      warn (
        checkNamespace (checkSecrets (phases.sort (
            # Checked after the transform: commonAnnotations can set the phase and weight.
            map (i: (phases.check context (i // { manifest = transform (checkSelectors i).manifest; })).manifest) kept
          )))
      );

  allNotes =
    lib.optional (config.notes != "") {
      name = config.name;
      package = null;
      text = config.notes;
    }
    ++ lib.concatMap (i: i.notes) (builtins.attrValues instances);
in
{
  imports = [
    (resourceSet {
      inherit loaded builtinRegistry;
      namespace = config.namespace.name;
      context = "release `${config.name}'";
    })
  ];

  options = {
    name = mkOption {
      type = types.strMatching labels.dnsLabel;
      description = "Release name (DNS label).";
    };
    version = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Version of the release's own resources, for the `app.kubernetes.io/version` label.";
    };
    standardLabels = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Add `app.kubernetes.io/{instance,name,managed-by}` (and `version` when set)
        labels to resources defined directly in the release. Package instances
        control their own labels with `package.standardLabels`.
      '';
    };
    namespace = mkOption {
      description = ''
        The release namespace: a name (`namespace = "apps";`) or
        `{ name; create; labels; annotations; }`. Namespaced resources that do not
        set a namespace go here. With `create = true` the release owns the
        namespace: deploy creates it before any phase and only destroying this
        release removes it (design D11).
      '';
      default = { };
      type = types.coercedTo types.str (name: { inherit name; }) (
        types.submodule {
          options = {
            name = mkOption {
              type = types.strMatching labels.dnsLabel;
              default = "default";
              description = "Namespace name.";
            };
            create = mkOption {
              type = types.bool;
              default = false;
              description = "Create and own the namespace.";
            };
            labels = mkOption {
              type = types.attrsOf types.str;
              default = { };
              example = {
                "pod-security.kubernetes.io/enforce" = "restricted";
              };
              description = "Labels of the owned namespace.";
            };
            annotations = mkOption {
              type = types.attrsOf types.str;
              default = { };
              description = "Annotations of the owned namespace.";
            };
          };
        }
      );
    };
    namespaceManifest = mkOption {
      type = types.nullOr types.attrs;
      readOnly = true;
      description = ''
        The owned Namespace (`namespace.create = true`), or null. It is applied on
        its own before the phases and is not part of `rendered` or `phased`.
      '';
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
            description = ''
              APIs served by the target cluster: "group/version" (core: "v1") or
              "group/version/Kind". Setting this replaces the profile's list; use
              `extraApiResources` to extend it.
            '';
          };
          extraApiResources = mkOption {
            type = types.listOf types.str;
            default = [ ];
            example = [ "monitoring.coreos.com/v1" ];
            description = "APIs added to `apiResources`, e.g. from CRDs installed on the cluster.";
          };
          features = mkOption {
            type = types.attrsOf types.anything;
            default = defaultProfile.features;
            description = ''
              Cluster features packages may adapt to (CNI, DNS, gateway, ingress, storage).
              Setting this, or any key of it, replaces the profile's whole feature set. To
              change one feature and keep the rest, extend the profile's features:
              `profile.features = nxube.profiles.canonical-k8s.features // { ingress = { enabled = true; className = "nginx"; }; };`.
            '';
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
    global = mkOption {
      type = types.attrsOf types.anything;
      default = { };
      description = ''
        Values shared with every package in the release, including dependencies.
        A package receives the keys it declares under `options.global`; setting a
        key no package declares is an error.
      '';
    };
    instances = mkOption {
      type = types.attrsOf (package.instanceType config.namespace.name);
      default = { };
      description = "Package instances: `instances.<name> = { package; values; namespace; enable; }`.";
    };
    instanceEvals = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "Evaluated instances (module-system results), for inspection and tests.";
    };
    commonLabels = mkOption {
      type = types.attrsOf types.str;
      default = { };
      example = {
        team = "payments";
      };
      description = ''
        Labels added to every rendered resource and to pod templates of built-in
        workloads; they override labels of the same key. Selectors are never
        changed, so evaluation fails when a common label would change a pod
        template label that the workload's own selector uses with another value.
        Keys under `nxube.dev/` are reserved for nxube and rejected.
      '';
    };
    commonAnnotations = mkOption {
      type = types.attrsOf types.str;
      default = { };
      description = "Annotations added to every rendered resource (not to pod templates).";
    };
    images = {
      registries = mkOption {
        type = types.attrsOf types.str;
        default = { };
        example = {
          "docker.io" = "registry.airgap";
        };
        description = ''
          Registry rewrites for every container image. Docker Hub names are
          normalised first: images without a registry count as `docker.io`
          (as in Docker, a first path component is a registry only if it
          contains `.` or `:`, is `localhost`, or has upper-case letters),
          `index.docker.io` and `registry-1.docker.io` are `docker.io`, and
          one-segment Docker Hub paths get `library/` (`redis` and
          `docker.io/redis` are both `docker.io/library/redis`).
        '';
      };
      replace = mkOption {
        type = types.attrsOf (
          types.submodule {
            options = {
              newName = mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "New image name, with or without registry, but without tag or digest (set those with `newTag` and `digest`).";
              };
              newTag = mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "New tag.";
              };
              digest = mkOption {
                type = types.nullOr types.str;
                default = null;
                example = "sha256:...";
                description = "Pin to a digest (drops the tag).";
              };
            };
          }
        );
        default = { };
        example = {
          redis.newTag = "7.4.1";
        };
        description = ''
          Replacements for specific images, keyed by image name without tag
          or digest (normalised, so `redis` matches `docker.io/redis:7.4` and
          `index.docker.io/library/redis:7.4`). A key or `newName` with a tag
          or digest is an error. The registry map applies to the result.
        '';
      };
    };
    retainCRDs = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Retain CustomResourceDefinitions (annotation `nxube.dev/retain`): deploy
        does not prune them and destroy leaves them, because deleting a CRD
        deletes every custom resource of its kind. A CRD can opt out with the
        annotation set to "false".
      '';
    };
    deploy.timeout = mkOption {
      type = types.strMatching "0*[1-9][0-9]*[smh]";
      default = "5m";
      description = ''
        How long deploy waits for each resource to become ready (rollouts,
        Jobs, CRDs). A resource can override it with the annotation
        `nxube.dev/timeout`; the apps' `--timeout` overrides both.
      '';
    };
    secrets.literal = mkOption {
      type = types.enum [
        "warn"
        "error"
        "allow"
      ];
      default = "warn";
      description = ''
        What to do when a Secret has literal `data`/`stringData` instead of
        `nxube.secretRef` placeholders: warn (default), fail, or allow silently.
      '';
    };
    imageInventory = mkOption {
      type = types.attrsOf (types.listOf types.str);
      readOnly = true;
      description = ''
        `images`: every container image of the rendered resources (all phases,
        after image rewrites) plus `extraImages`, sorted, each image listed once
        per normalised reference: when spellings of the same image remain
        (`redis:7`, `docker.io/library/redis:7`), the first in sort order is kept.
        `registries`: their registries, as named in the image references. A
        registry allowlist needs these, plus the hosts some registries serve
        pulls from (for `docker.io`: `registry-1.docker.io`, `auth.docker.io`
        and a CDN host).
      '';
    };
    notes = mkOption {
      type = types.lines;
      default = "";
      description = "Release-level text shown after a successful deploy.";
    };
    notesText = mkOption {
      type = types.str;
      readOnly = true;
      description = "All notes (release and package instances), as printed after deploy.";
    };
    rendered = mkOption {
      type = types.listOf types.attrs;
      readOnly = true;
      internal = true;
      description = "Rendered manifests, all phases.";
    };
    phased = mkOption {
      type = types.attrsOf (types.listOf types.attrs);
      readOnly = true;
      description = "Rendered manifests by phase: `phased.<phase>` for every phase in `nxube.lib.phases.all`.";
    };
  };

  config = {
    kubernetesMinor = minor;
    instanceEvals = lib.mapAttrs (_: i: i.eval) instances;
    # Forcing the name validates it even for releases without resources.
    rendered = builtins.addErrorContext "while rendering release `${
      let
        n = builtins.tryEval config.name;
      in
      if n.success then n.value else "<invalid name>"
    }'" (builtins.seq config.name final);
    phased = phases.group config.rendered;
    namespaceManifest = if namespaceManifest == null then null else transform namespaceManifest;
    imageInventory =
      let
        rewrite = transforms.rewriteImage { inherit (config.images) registries replace; };
        extra = map rewrite (config.extraImages ++ lib.concatMap (i: i.extraImages) (builtins.attrValues instances));
        # One entry per image: spellings of the same reference ("redis:7",
        # "docker.io/library/redis:7") count once; the first in sort order is kept.
        images =
          lib.sort lib.lessThan (
            map builtins.head (
              builtins.attrValues (
                builtins.groupBy (i: transforms.formatImage (transforms.parseImage i)) (
                  lib.sort lib.lessThan (lib.concatMap transforms.images config.rendered ++ extra)
                )
              )
            )
          );
      in
      {
        inherit images;
        registries = lib.unique (lib.sort lib.lessThan (map (i: (transforms.parseImage i).registry) images));
      };
    # Blocks separated by a blank line; ends with a newline unless empty.
    notesText =
      let
        block =
          n:
          let
            text = lib.removeSuffix "\n" n.text;
          in
          if n.package == null then text else "== ${n.name} (${n.package}) ==\n${text}";
      in
      lib.optionalString (allNotes != [ ]) (lib.concatMapStringsSep "\n\n" block allNotes + "\n");
  };
}
