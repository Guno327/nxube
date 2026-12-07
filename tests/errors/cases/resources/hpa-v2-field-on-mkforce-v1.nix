# With apiVersion = mkForce "autoscaling/v1", the v1 schema applies: the v2
# field `metrics' must be rejected.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    resources.horizontalpodautoscalers.web = {
      apiVersion = lib.mkForce "autoscaling/v1";
      spec = {
        scaleTargetRef = { kind = "Deployment"; name = "web"; };
        maxReplicas = 5;
        metrics = [ { type = "Resource"; resource = { name = "cpu"; target = { type = "Utilization"; averageUtilization = 80; }; }; } ];
      };
    };
  }
]
