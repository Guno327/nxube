{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { manifests = [ { apiVersion = "v1"; kind = "ConfigMap"; } ]; } ]
