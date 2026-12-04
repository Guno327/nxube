{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [ { secrets.literal = "error"; resources.secrets.db.data.password = "aHVudGVyMg=="; } ]
