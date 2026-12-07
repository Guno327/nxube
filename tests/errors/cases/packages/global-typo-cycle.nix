# A dependency cycle cut by `enable`: the undeclared-global check consults the
# disabled back-reference without following it, and still fails.
{ lib, nxube }:
let
  pkg =
    name: dep: enable:
    { instance, ... }:
    {
      package = {
        inherit name;
        version = "1.0.0";
      };
      dependencies.${dep} = {
        package = if dep == "a" then a else b;
        inherit enable;
      };
      resources.configmaps.${instance.name}.data.x = "y";
    };
  a = pkg "a" "b" true;
  b = pkg "b" "a" false;
in
import ./_release.nix { inherit lib nxube; } [
  {
    global.imageRegistyr = "registry.airgap";
    instances.a.package = a;
  }
]
