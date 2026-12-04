{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { resources.deployments.web.spec = { replicas = "three"; selector = { }; template = { }; }; } ]
