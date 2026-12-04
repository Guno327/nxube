{ lib, nxube }:
import ../../../eval-schema.nix { inherit lib nxube; } {
  schema = { type = "object"; properties.policy = { type = "string"; enum = [ "Always" "Never" ]; }; };
  value.policy = "Sometimes";
}
