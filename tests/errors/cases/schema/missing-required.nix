{ lib, nxube }:
import ../../../eval-schema.nix { inherit lib nxube; } {
  schema = { type = "object"; required = [ "name" ]; properties = { name.type = "string"; image.type = "string"; }; };
  value.image = "nginx";
}
