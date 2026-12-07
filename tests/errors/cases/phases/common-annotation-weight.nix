# A weight set through commonAnnotations is validated like one set on a resource.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    commonAnnotations."nxube.dev/weight" = "high";
    resources.configmaps.a = { };
  }
]
