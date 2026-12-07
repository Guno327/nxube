# A raw manifest without metadata.namespace and a typed resource of the same
# name are compared by the identity check, not merged at one option path.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { _file = "values/prod.nix"; resources.configmaps.settings.data.x = "1"; }
  { _file = "raw.nix"; manifests = [ { apiVersion = "v1"; kind = "ConfigMap"; metadata.name = "settings"; data.y = "2"; } ]; }
]
