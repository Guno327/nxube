# Packages and instances (design D4, task 3.1).
#
# A package is a module. It sets `package` metadata, declares typed values
# under `options.values`, and defines `resources` (and optionally `crds` and
# `manifests`) from `config.values` and the module arguments:
#   release  = { name, namespace, profile, kubernetesMinor, hasApi, hasKind }
#              e.g. release.hasApi "monitoring.coreos.com/v1", release.hasKind "apps/v1" "Deployment"
#   instance = { name, namespace }
#   nxube    = the nxube library
#
#   { config, lib, release, instance, ... }:
#   {
#     options.values.replicas = lib.mkOption { type = lib.types.int; default = 1; };
#     config = {
#       package = { name = "web-app"; version = "1.0.0"; };
#       resources.deployments.${instance.name}.spec.replicas = config.values.replicas;
#     };
#   }
#
# A release instantiates packages with `instances.<name>`; each instance is
# evaluated on its own (option paths are prefixed with `instances.<name>`), and
# its rendered resources are lifted into the release.
{
  lib,
  resourceSet,
  labels,
}:
let
  inherit (lib) types mkOption;

  # Module: metadata options, plus the shared resource set.
  base = args: {
      imports = [ (resourceSet args) ];
      options.dependencies = mkOption {
        type = types.attrsOf (instanceType args.namespace);
        default = { };
        description = ''
          Packages this package depends on: `dependencies.<name> = { package; values;
          enable; namespace; }`. Each is rendered as instance `<instance>-<name>`.
        '';
      };
      options.package = {
        name = mkOption {
          type = types.strMatching labels.dnsLabel;
          description = "Package name (DNS label).";
        };
        version = mkOption {
          type = types.str;
          description = "Package version.";
        };
        description = mkOption {
          type = types.str;
          default = "";
          description = "One-line description.";
        };
        kubernetesVersions = {
          min = mkOption {
            type = types.nullOr (types.strMatching "[0-9]+\\.[0-9]+");
            default = null;
            example = "1.30";
            description = "Oldest supported Kubernetes minor version (inclusive).";
          };
          max = mkOption {
            type = types.nullOr (types.strMatching "[0-9]+\\.[0-9]+");
            default = null;
            example = "1.36";
            description = "Newest supported Kubernetes minor version (inclusive).";
          };
        };
        notes = mkOption {
          type = types.lines;
          default = "";
          description = "Text shown after a successful deploy (replaces NOTES.txt).";
        };
        standardLabels = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Add `app.kubernetes.io/{instance,name,version,managed-by}` labels to every
            resource. Labels a resource sets itself always win.
          '';
        };
      };
    };

  # Value definitions keep their source file, so errors name e.g. values/prod.nix.
  # A definition is an attrset, a function returning one ({ lib, release,
  # instance, ... }: { ... }), or a path to a .nix or .json file holding either.
  valueModule =
    def:
    let
      v = def.value;
      isFile = builtins.isPath v || builtins.isString v;
      file = if isFile then toString v else def.file;
      path = toString v;
      content =
        if !isFile then
          v
        else if lib.hasSuffix ".json" path then
          builtins.fromJSON (builtins.readFile v)
        else if lib.hasSuffix ".yaml" path || lib.hasSuffix ".yml" path then
          throw "nxube: values file `${path}': YAML needs import-from-derivation; use `values = nxube.lib.importYAML { inherit pkgs; } ${path};' or convert it to .nix/.json"
        else
          import v;
    in
    {
      _file = file;
      imports = [
        (
          if builtins.isFunction content then
            lib.setFunctionArgs (args: { config.values = content args; }) (lib.functionArgs content)
          else
            { config.values = content; }
        )
      ];
    };

  isValueDef = v: builtins.isAttrs v || builtins.isFunction v || builtins.isPath v || builtins.isString v;

  valuesType = lib.mkOptionType {
    name = "packageValues";
    description = "package values (attrset, function, path to a .nix/.json file, or a list of these)";
    check = v: isValueDef v || (builtins.isList v && lib.all isValueDef (lib.flatten v));
    # Keep every definition with its file (lists expand in order); they are
    # merged by the package's own module system, with its types and priorities.
    merge =
      _loc: defs:
      lib.concatMap (
        d: if builtins.isList d.value then map (value: d // { inherit value; }) (lib.flatten d.value) else [ d ]
      ) defs;
  };

  # Submodule type of `instances.<name>`.
  instanceType =
    releaseNamespace:
    types.submodule (
      # The name is validated in evalInstance, not here: the docs generator
      # evaluates this submodule with a `<name>` placeholder.
      _:
      {
        options = {
          package = mkOption {
            type = types.raw;
            description = "The package: a module (attrset, function or path).";
          };
          values = mkOption {
            type = valuesType;
            default = { };
            description = ''
              Values for the package. Several definitions (inline, files) merge with
              module-system priorities; `lib.mkForce` wins over all others.
            '';
          };
          namespace = mkOption {
            type = types.strMatching labels.dnsLabel;
            default = releaseNamespace;
            defaultText = lib.literalExpression "config.namespace";
            description = "Namespace for this instance's namespaced resources.";
          };
          enable = mkOption {
            type = types.bool;
            default = true;
            description = "Whether to render this instance.";
          };
        };
      }
    );

  # Options under `values` that have no value: [ "image" "db.host" ].
  missingValues =
    prefix: eval:
    let
      walk =
        o:
        if lib.isOption o then
          (if o.isDefined then [ ] else [ (lib.concatStringsSep "." (lib.drop (builtins.length prefix + 1) o.loc)) ])
        else if builtins.isAttrs o then
          lib.concatMap walk (builtins.attrValues (builtins.removeAttrs o [ "_module" ]))
        else
          [ ];
    in
    if eval.options ? values then walk eval.options.values else [ ];

  # `global` keys declared by an evaluated instance. A disabled package is
  # never rendered, but its declarations still count, so a release-wide value
  # stays valid when the only package declaring it is switched off. Its
  # dependencies come from its values, which may be incomplete: if they fail,
  # only its own (options-only) declarations count.
  globalsOf =
    enabled: i:
    if enabled then
      i.globals
    else
      let
        r = builtins.tryEval (builtins.deepSeq i.globals i.globals);
      in
      if r.success then r.value else i.ownGlobals;

  # Evaluate one instance and, recursively, its enabled dependencies.
  # Returns { eval, items, globals }: `globals` are the `global` keys declared
  # by this package and all its dependencies, enabled or not.
  evalInstance =
    {
      name, # instance name (dependencies: "<parent>-<dependency>")
      inst, # the instances.<name> / dependencies.<name> config
      prefix, # option path prefix, e.g. [ "instances" "web" ]
      release, # { name, namespace, profile, kubernetesMinor, global }
      loaded,
      builtinRegistry,
      nxube,
      parent ? null, # parent package name, for messages
      localName ? name, # the attribute name under instances/dependencies
    }:
    let
      context = "release `${release.name}', instance `${name}'${lib.optionalString (parent != null) " (dependency of ${parent})"}";
      specialArgs = {
        inherit nxube;
        release = builtins.removeAttrs release [ "global" ];
        instance = {
          inherit name;
          inherit (inst) namespace;
        };
      };
      packageModules = [
        (base {
          inherit loaded builtinRegistry context prefix;
          inherit (inst) namespace;
        })
        inst.package
      ];

      # `global` keys this package declares. Option declarations never depend
      # on config, so evaluating the options alone is safe and cheap.
      declaredGlobals = builtins.attrNames (
        (lib.evalModules {
          inherit prefix specialArgs;
          modules = packageModules;
        }).options.global or { }
      );
      globalModule = {
        _file = "release `${release.name}' (global)";
        config.global = lib.filterAttrs (n: _: builtins.elem n declaredGlobals) release.global;
      };

      eval = lib.evalModules {
        inherit prefix specialArgs;
        modules =
          packageModules
          # Empty definitions (including the default) are skipped, so packages
          # without values work.
          ++ map valueModule (lib.filter (d: d.value != { }) inst.values)
          ++ lib.optional (declaredGlobals != [ ]) globalModule;
      };
      pkg = eval.config.package;
      standardLabels = labels.standard {
        instance = name;
        inherit (pkg) name version;
      };
      missing = missingValues prefix eval;
      label = "${context} (package `${pkg.name}' ${pkg.version})";
      failedAssertions = map (a: a.message) (lib.filter (a: !a.assertion) eval.config.assertions);

      # Design D12: the profile's major.minor must be inside the declared range.
      inherit (pkg.kubernetesVersions) min max;
      versionOk =
        (min == null || lib.versionAtLeast release.kubernetesMinor min)
        && (max == null || lib.versionAtLeast max release.kubernetesMinor);
      range =
        if min != null && max != null then
          "${min} to ${max}"
        else if min != null then
          "${min} or later"
        else
          "up to ${max}";
      warn = x: lib.foldr (w: lib.warn "nxube: ${label}: ${w}") x eval.config.warnings;

      allDependencies = lib.mapAttrs (
        dep: depInst:
        evalInstance {
          name = "${name}-${dep}";
          inst = depInst;
          prefix = prefix ++ [
            "dependencies"
            dep
          ];
          parent = pkg.name;
          localName = dep;
          inherit
            release
            loaded
            builtinRegistry
            nxube
            ;
        }
      ) eval.config.dependencies;
      dependencies = lib.filterAttrs (dep: _: eval.config.dependencies.${dep}.enable) allDependencies;
    in
    {
      inherit eval dependencies;
      ownGlobals = declaredGlobals;
      extraImages = eval.config.extraImages ++ lib.concatMap (d: d.extraImages) (builtins.attrValues dependencies);
      globals = lib.unique (
        declaredGlobals
        ++ lib.concatLists (
          lib.mapAttrsToList (dep: d: globalsOf eval.config.dependencies.${dep}.enable d) allDependencies
        )
      );
      notes =
        lib.optional (pkg.notes != "") {
          inherit name;
          package = pkg.name;
          text = pkg.notes;
        }
        ++ lib.concatMap (d: d.notes) (builtins.attrValues dependencies);
      # Shown as "… while evaluating release `r', instance `i' (package `p' v)"
      # above module-system errors, which name the option path and file but
      # not the release or package. The package name is read defensively: it
      # may be what failed.
      items =
        let
          p = builtins.tryEval "${pkg.name}' ${pkg.version}";
          errorContext = "while evaluating ${context}${lib.optionalString p.success " (package `${p.value})"}";
        in
        builtins.addErrorContext errorContext (
        if builtins.match labels.dnsLabel localName == null then
          throw "nxube: instance name `${localName}' is not a valid DNS label (lowercase letters, digits and `-', at most 63 characters)"
        else if !versionOk then
          throw "nxube: ${label} supports Kubernetes ${range}, but profile `${release.profile.name}' is Kubernetes ${release.profile.kubernetesVersion}"
        else if missing != [ ] then
          throw "nxube: ${label} is missing required value${lib.optionalString (builtins.length missing > 1) "s"}: ${lib.concatStringsSep ", " missing}"
        else if failedAssertions != [ ] then
          throw "nxube: ${label}: assertion failed:\n${lib.concatMapStringsSep "\n" (m: "  - ${m}") failedAssertions}"
        else
          warn
          (
            map (
              i:
              i
              // {
                location = "${i.location} [package ${pkg.name}]";
                # Forced deeply under the context, so errors anywhere inside a
                # manifest name the release, instance and package.
                manifest =
                  let
                    m = if pkg.standardLabels then labels.apply standardLabels i.manifest else i.manifest;
                  in
                  builtins.addErrorContext errorContext (builtins.deepSeq m m);
              }
            ) eval.config.items
            ++ lib.concatMap (d: d.items) (builtins.attrValues dependencies)
          )
      );
    };
in
{
  inherit instanceType evalInstance globalsOf;
}
