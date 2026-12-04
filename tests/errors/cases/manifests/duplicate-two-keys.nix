# Two keys resolve to the same ConfigMap apps/settings with different data.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { _file = "modules/a.nix"; resources.configmaps.a = { metadata.name = "settings"; data.x = "1"; }; }
  { _file = "modules/b.nix"; resources.configmaps.settings.data.x = "2"; }
]
