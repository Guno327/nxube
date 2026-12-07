{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  {
    _file = "raw.nix";
    manifests = [ { apiVersion = "v1"; kind = "Service"; metadata.name = "web"; spec.ports = [ { port = "eighty"; } ]; } ];
  }
]
