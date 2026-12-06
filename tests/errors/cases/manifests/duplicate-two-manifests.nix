# Two different raw manifests for one object fail as a duplicate resource,
# even when one sets the default namespace and the other does not. Each
# location names the file and the position of its manifest.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    _file = "raw.nix";
    manifests = [
      { apiVersion = "v1"; kind = "ConfigMap"; metadata.name = "other"; }
      { apiVersion = "v1"; kind = "ConfigMap"; metadata.name = "settings"; data.x = "1"; }
    ];
  }
  {
    _file = "more.nix";
    manifests = [
      [ null { apiVersion = "v1"; kind = "ConfigMap"; metadata = { name = "settings"; namespace = "apps"; }; data.y = "2"; } ]
    ];
  }
]
