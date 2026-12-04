# Test helper: evaluate `value` against the type converted from `schema` and
# return the rendered (null-stripped) result. Shared by unit and error tests.
{ lib, nxube }:
{
  schema,
  value,
  defs ? { },
}:
let
  type = nxube.schema.toType { resolve = name: defs.${name}; } schema;
  cfg =
    (lib.evalModules {
      modules = [
        { options.v = lib.mkOption { inherit type; }; }
        { v = value; }
      ];
    }).config;
in
nxube.schema.stripNulls (builtins.fromJSON (builtins.toJSON cfg.v))
