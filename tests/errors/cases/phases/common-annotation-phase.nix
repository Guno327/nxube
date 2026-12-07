# A phase set through commonAnnotations is validated like one set on a resource.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    commonAnnotations."nxube.dev/phase" = "bogus";
    resources.configmaps.a = { };
    resources.configmaps.b = { };
  }
]
