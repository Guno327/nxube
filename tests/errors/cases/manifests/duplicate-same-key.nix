# The spec scenario: two modules define ConfigMap `settings' with conflicting contents.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { _file = "modules/a.nix"; resources.configmaps.settings.data.x = "1"; }
  { _file = "modules/b.nix"; resources.configmaps.settings.data.x = "2"; }
]
