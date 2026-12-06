# Two different raw manifests for one object fail as a duplicate resource,
# even when one sets the default namespace and the other does not.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    _file = "raw.nix";
    manifests = [
      { apiVersion = "v1"; kind = "ConfigMap"; metadata.name = "settings"; data.x = "1"; }
      { apiVersion = "v1"; kind = "ConfigMap"; metadata = { name = "settings"; namespace = "apps"; }; data.y = "2"; }
    ];
  }
]
