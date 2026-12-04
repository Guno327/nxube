{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { resources.configmaps.c.metadata.annotations."nxube.dev/weight" = "high"; } ]
