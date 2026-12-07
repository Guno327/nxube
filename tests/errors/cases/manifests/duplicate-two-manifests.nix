# Two different raw manifests for one object fail as a duplicate resource,
# even when one sets the default namespace and the other does not. Each
# variant gets its own line, naming its file and the fields that differ.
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
      [ null { apiVersion = "v1"; kind = "ConfigMap"; metadata = { name = "settings"; namespace = "apps"; labels.a = "b"; }; data.y = "2"; } ]
    ];
  }
]
