{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { instances.w.package = { package = { name = "w"; version = "1.0.0"; }; warnings = [ "this package is deprecated" ]; }; }
]
