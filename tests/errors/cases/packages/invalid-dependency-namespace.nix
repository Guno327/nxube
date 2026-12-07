# A dependency namespace must be a DNS label, like the release namespace.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    instances.site.package = {
      package = { name = "site"; version = "1.0.0"; };
      dependencies.cache = { package = ../../../fixtures/packages/redis.nix; namespace = "Bad_NS!"; };
    };
  }
]
