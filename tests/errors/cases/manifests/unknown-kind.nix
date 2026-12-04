{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { manifests = [ { apiVersion = "monitoring.coreos.com/v1"; kind = "ServiceMonitor"; metadata.name = "web"; } ]; }
]
