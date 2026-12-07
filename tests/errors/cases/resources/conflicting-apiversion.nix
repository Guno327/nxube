# Two plain apiVersion definitions that differ conflict, as for any option.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { resources.horizontalpodautoscalers.web.apiVersion = "autoscaling/v1"; }
  {
    resources.horizontalpodautoscalers.web = {
      apiVersion = "autoscaling/v2";
      spec = { scaleTargetRef = { kind = "Deployment"; name = "web"; }; maxReplicas = 5; };
    };
  }
]
