{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { instances.web = { package = ../../../fixtures/packages/web.nix; values = { image = "i"; replica = 2; }; }; }
]
