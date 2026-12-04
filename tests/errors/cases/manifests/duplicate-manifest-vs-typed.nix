{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { _file = "values/prod.nix"; resources.configmaps.settings.data.x = "1"; }
  { _file = "raw.nix"; manifests = [ { apiVersion = "v1"; kind = "ConfigMap"; metadata = { name = "settings"; namespace = "apps"; }; data.x = "2"; } ]; }
]
