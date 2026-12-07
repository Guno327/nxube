{ lib, nxube }:
import ../packages/_release.nix { inherit lib nxube; } [
  {
    images.replace.redis.newName = "bitnami/redis:7.4";
    resources.pods.a.spec.containers = [ { name = "a"; image = "redis:6"; } ];
  }
]
