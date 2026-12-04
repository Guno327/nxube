{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { instances.site.package = { package = { name = "site"; version = "1.0.0"; }; dependencies.frontend.package = ../../../fixtures/packages/web.nix; }; }
]
