# An explicit null metadata.name is reported with the resource's path.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    resources.configmaps.web = {
      metadata = lib.mkForce { name = null; };
      data.x = "y";
    };
  }
]
