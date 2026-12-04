{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { resources.deployments.web.spec = { replica = 3; selector = { }; template = { }; }; } ]
