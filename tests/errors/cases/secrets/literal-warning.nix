{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { _file = "db.nix"; resources.secrets.db.stringData.password = "hunter2"; } ]
