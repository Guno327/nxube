# A package name is a DNS label: at most 63 characters.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    instances.x.package = {
      package = { name = lib.strings.replicate 64 "a"; version = "1.0.0"; };
      resources.configmaps.x = { };
    };
  }
]
