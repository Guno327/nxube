# An apiVersion under mkForce is still checked against the served versions.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    resources.horizontalpodautoscalers.web = {
      apiVersion = lib.mkForce "autoscaling/v2beta1";
      spec = { scaleTargetRef = { kind = "Deployment"; name = "web"; }; maxReplicas = 5; };
    };
  }
]
