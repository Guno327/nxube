{ lib, nxube }:
import ../packages/_release.nix { inherit lib nxube; } [
  {
    images.replace = {
      redis.newTag = "7.4.1";
      "docker.io/library/redis".newTag = "7.4.2";
    };
    resources.pods.a.spec.containers = [ { name = "a"; image = "redis:7"; } ];
  }
]
