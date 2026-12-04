# The default (preferred) HPA version is autoscaling/v2, which has no
# targetCPUUtilizationPercentage: the field must be rejected.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { resources.horizontalpodautoscalers.web.spec = { scaleTargetRef = { kind = "Deployment"; name = "web"; }; maxReplicas = 5; targetCPUUtilizationPercentage = 80; }; }
]
