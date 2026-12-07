{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { resources.jobs.j.metadata.annotations."nxube.dev/timeout" = "1m30s"; } ]
