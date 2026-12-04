{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { _file = "jobs.nix"; resources.configmaps.c.metadata.annotations."nxube.dev/phase" = "predeploy"; } ]
