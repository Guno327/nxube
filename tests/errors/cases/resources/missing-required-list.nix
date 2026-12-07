# Required list fields must be set: `[]` is not used in their place.
{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { resources.pods.hello.spec = { }; } ]
