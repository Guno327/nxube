{ lib, nxube }:
import ../packages/_release.nix { inherit lib nxube; } [
  {
    images.replace."busybox@sha256:aaa".newTag = "1.37";
    resources.pods.a.spec.containers = [ { name = "a"; image = "busybox:1.30"; } ];
  }
]
