# Spec: replicas >= 2 whenever highAvailability is true.
{ lib, nxube }:
let
  pkg = { config, lib, ... }: {
    options.values = {
      replicas = lib.mkOption { type = lib.types.int; default = 1; };
      highAvailability = lib.mkEnableOption "high availability";
    };
    config = {
      package = { name = "ha"; version = "1.0.0"; };
      assertions = [ {
        assertion = config.values.highAvailability -> config.values.replicas >= 2;
        message = "highAvailability needs replicas >= 2 (got ${toString config.values.replicas})";
      } ];
    };
  };
in
import ./_release.nix { inherit lib nxube; } [ { instances.db = { package = pkg; values.highAvailability = true; }; } ]
