{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    global.imageRegistyr = "registry.airgap";
    instances.app = {
      package = ../../../fixtures/packages/app.nix;
      enable = false;
    };
  }
]
