# The error must name the values file that holds the wrong value.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { instances.web = { package = ../../../fixtures/packages/web.nix; values = [ { image = "i"; } ../../../fixtures/values/bad.nix ]; }; }
]
