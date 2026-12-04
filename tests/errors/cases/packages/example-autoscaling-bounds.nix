{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    instances.web = {
      package = ../../../../examples/web-app/package.nix;
      values = { image = "w"; autoscaling = { enable = true; minReplicas = 5; maxReplicas = 3; }; };
    };
  }
]
