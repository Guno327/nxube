{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { instances.Cache_A.package = ../../../fixtures/packages/redis.nix; } ]
