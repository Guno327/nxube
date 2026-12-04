{ lib, nxube }:
import ../../../eval-schema.nix { inherit lib nxube; } {
  schema = { type = "object"; properties.spec = { type = "object"; properties.replicas.type = "integer"; }; };
  value.spec.replicas = "three";
}
