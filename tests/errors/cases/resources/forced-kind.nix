# kind cannot be overridden, not even with mkForce.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    resources.configmaps.web = {
      kind = lib.mkForce "Secret";
      data.x = "y";
    };
  }
]
