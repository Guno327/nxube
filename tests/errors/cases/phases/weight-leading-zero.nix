# A zero-padded weight gets the normal error, not a raw toInt error.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { resources.configmaps.c.metadata.annotations."nxube.dev/weight" = "05"; } ]
