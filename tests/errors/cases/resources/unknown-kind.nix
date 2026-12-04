{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { resources.deployment.web = { }; } ]
