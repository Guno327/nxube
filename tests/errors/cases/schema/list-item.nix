{ lib, nxube }:
import ../../../eval-schema.nix { inherit lib nxube; } {
  schema = { type = "object"; properties.ports = { type = "array"; items = { type = "object"; properties.port.type = "integer"; }; }; };
  value.ports = [ { port = "80"; } ];
}
