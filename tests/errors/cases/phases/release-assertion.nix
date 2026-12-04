{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { assertions = [ { assertion = false; message = "namespace must not be default"; } ]; } ]
