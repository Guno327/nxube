# Packages and instances (design D4, task 3.1).
#
# A package is a module. It sets `package` metadata, declares typed values
# under `options.values`, and defines `resources` (and optionally `crds` and
# `manifests`) from `config.values` and the module arguments:
#   release  = { name, namespace, profile, kubernetesMinor }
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
{ lib, resourceSet }:
let
  inherit (lib) types mkOption;

  # Module: metadata options, plus the shared resource set.
  base = args: {
      imports = [ (resourceSet args) ];
      options.package = {
        name = mkOption {
          type = types.strMatching "[a-z0-9]([-a-z0-9]*[a-z0-9])?";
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
      { name, ... }:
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
            type = types.str;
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
    eval:
    let
      walk =
        o:
        if lib.isOption o then
          (if o.isDefined then [ ] else [ (lib.concatStringsSep "." (lib.drop 3 o.loc)) ])
        else if builtins.isAttrs o then
          lib.concatMap walk (builtins.attrValues (builtins.removeAttrs o [ "_module" ]))
        else
          [ ];
    in
    if eval.options ? values then walk eval.options.values else [ ];

  # Evaluate one instance. Returns { eval, items }.
  evalInstance =
    {
      name,
      inst,
      release, # { name, namespace, profile, kubernetesMinor }
      loaded,
      builtinRegistry,
      nxube,
    }:
    let
      prefix = [
        "instances"
        name
      ];
      context = "release `${release.name}', instance `${name}'";
      eval = lib.evalModules {
        inherit prefix;
        modules = [
          (base {
            inherit loaded builtinRegistry context prefix;
            inherit (inst) namespace;
          })
          inst.package
        ]
        # Empty definitions (including the default) are skipped, so packages
        # without values work.
        ++ map valueModule (lib.filter (d: d.value != { }) inst.values);
        specialArgs = {
          inherit nxube release;
          instance = {
            inherit name;
            inherit (inst) namespace;
          };
        };
      };
      pkg = eval.config.package;
      missing = missingValues eval;
      label = "${context} (package `${pkg.name}' ${pkg.version})";
    in
    {
      inherit eval;
      items =
        if missing != [ ] then
          throw "nxube: ${label} is missing required value${lib.optionalString (builtins.length missing > 1) "s"}: ${lib.concatStringsSep ", " missing}"
        else
          map (i: i // { location = "${i.location} [package ${pkg.name}]"; }) eval.config.items;
    };
in
{
  inherit instanceType evalInstance;
}
