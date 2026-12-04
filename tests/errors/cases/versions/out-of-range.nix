# Spec: supports 1.30 to 1.34, profile is 1.36.
{ lib, nxube }:
import ../packages/_release.nix { inherit lib nxube; } [ { instances.old.package = import ./_pkg.nix { min = "1.30"; max = "1.34"; }; } ]
