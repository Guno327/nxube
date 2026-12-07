# A forced null kind is rejected like any other kind override.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    resources.configmaps.web = {
      kind = lib.mkForce null;
      data.x = "y";
    };
  }
]
