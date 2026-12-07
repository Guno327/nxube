{ lib, nxube }:
import ../packages/_release.nix { inherit lib nxube; } [
  {
    images.replace."nginx:1.25".newTag = "1.27";
    resources.pods.a.spec.containers = [ { name = "a"; image = "nginx:1.20"; } ];
  }
]
