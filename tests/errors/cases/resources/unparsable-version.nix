{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { profile.kubernetesVersion = "latest"; resources.configmaps.c = { }; } ]
