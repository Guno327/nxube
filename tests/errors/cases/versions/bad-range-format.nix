{ lib, nxube }:
import ../packages/_release.nix { inherit lib nxube; } [ { instances.x.package = import ./_pkg.nix { min = "1.30.2"; }; } ]
