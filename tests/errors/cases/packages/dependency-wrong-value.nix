# A bad value passed down to a dependency names the dependency path.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { instances.app = { package = ../../../fixtures/packages/app.nix; values.redis.size = 8; }; }
]
