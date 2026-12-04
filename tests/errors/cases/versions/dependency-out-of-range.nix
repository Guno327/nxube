{ lib, nxube }:
import ../packages/_release.nix { inherit lib nxube; } [
  { instances.app.package = { package = { name = "app"; version = "1.0.0"; }; dependencies.db.package = import ./_pkg.nix { max = "1.35"; }; }; }
]
