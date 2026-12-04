{ lib, nxube }:
import ../packages/_release.nix { inherit lib nxube; } [ { instances.new.package = import ./_pkg.nix { min = "1.37"; }; } ]
