# A namespaced kind with an explicit null namespace is reported with its path.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    resources.configmaps.web = {
      metadata.namespace = null;
      data.x = "y";
    };
  }
]
