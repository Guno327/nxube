# An instance namespace must be a DNS label, like the release namespace.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { instances.cache = { package = ../../../fixtures/packages/redis.nix; namespace = "Bad_NS!"; }; }
]
