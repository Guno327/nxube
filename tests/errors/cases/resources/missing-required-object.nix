# Required object fields must be set: `{}` is not used in their place.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { resources.deployments.hello.spec = { replicas = 1; selector.matchLabels.app = "hello"; }; }
]
