# An error inside a dependency's resources names the full nested path.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    instances.site.package = {
      package = { name = "site"; version = "1.0.0"; };
      dependencies.cache.package = { package = { name = "cache"; version = "1.0.0"; }; resources.configmaps.c.dta = { }; };
    };
  }
]
