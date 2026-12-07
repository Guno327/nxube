# A ReplicationController's selector is a plain map, not matchLabels.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    commonLabels.app = "shop";
    resources.replicationcontrollers.web.spec = {
      selector.app = "web";
      template.metadata.labels.app = "web";
      template.spec.containers = [ { name = "c"; image = "nginx"; } ];
    };
  }
]
