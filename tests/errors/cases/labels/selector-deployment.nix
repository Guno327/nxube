# A common label must not change a pod template label that the selector uses.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    _file = "web.nix";
    commonLabels."app.kubernetes.io/name" = "shop";
    resources.deployments.web.spec = {
      selector.matchLabels."app.kubernetes.io/name" = "web";
      template.metadata.labels."app.kubernetes.io/name" = "web";
      template.spec.containers = [ { name = "c"; image = "nginx"; } ];
    };
  }
]
