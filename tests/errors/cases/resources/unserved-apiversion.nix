{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { resources.deployments.web.apiVersion = "apps/v1beta2"; } ]
