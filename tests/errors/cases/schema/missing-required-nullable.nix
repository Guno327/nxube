# A required field that is nullable must still be set (null is accepted;
# see testSchemaNullable).
{ lib, nxube }:
import ../../../eval-schema.nix { inherit lib nxube; } {
  schema = { type = "object"; required = [ "name" ]; properties = { name = { type = "string"; nullable = true; }; image.type = "string"; }; };
  value.image = "nginx";
}
