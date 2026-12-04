# Spec: an invalid value in values/prod.nix names the file, the option path,
# the release and the package.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    instances.web = {
      package = ../../../fixtures/packages/web.nix;
      values = [ { image = "nginx:1.29"; } ../../../fixtures/values/broken/values/prod.nix ];
    };
  }
]
