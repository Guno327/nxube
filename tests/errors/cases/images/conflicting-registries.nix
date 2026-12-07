{ lib, nxube }:
import ../packages/_release.nix { inherit lib nxube; } [
  {
    images.registries = {
      "docker.io" = "registry.airgap";
      "index.docker.io" = "mirror.airgap";
    };
    resources.pods.a.spec.containers = [ { name = "a"; image = "redis:7"; } ];
  }
]
