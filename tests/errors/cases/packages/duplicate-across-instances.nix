{ lib, nxube }:
let
  pkg = data: { package = { name = "shared"; version = "1.0.0"; }; resources.configmaps.shared = { inherit data; }; };
in
import ./_release.nix { inherit lib nxube; } [
  { instances.a.package = pkg { v = "a"; }; instances.b.package = pkg { v = "b"; }; }
]
