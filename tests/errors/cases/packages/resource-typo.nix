# A typo inside a package's resources names the instance path.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { instances.broken.package = { package = { name = "broken"; version = "0.1.0"; }; resources.configmaps.c.dta.x = "1"; }; }
]
