{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { profile.kubernetesVersion = "1.30.2"; resources.configmaps.c = { }; } ]
