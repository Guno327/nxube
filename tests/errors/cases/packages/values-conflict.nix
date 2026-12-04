# Two value definitions set replicas at the same priority.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { instances.web = { package = ../../../fixtures/packages/web.nix; values = [ { image = "i"; } ../../../fixtures/values/prod.nix { replicas = 3; } ]; }; }
]
