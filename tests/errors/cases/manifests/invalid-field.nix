{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { manifests = [ { apiVersion = "v1"; kind = "Service"; metadata = { name = "web"; namespace = "front"; }; spec.portz = [ ]; } ]; }
]
