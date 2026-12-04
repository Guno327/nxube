{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { instances.app.package = { package = { name = "app"; version = "1.0.0"; }; resources.secrets.app.stringData.key = "x"; }; }
]
