# Test parent package (task 3.3): depends on redis, passes values down,
# reads the shared imageRegistry.
{
  config,
  lib,
  instance,
  ...
}:
let
  inherit (lib) types mkOption;
  cfg = config.values;
  registry = config.global.imageRegistry;
in
{
  options.values = {
    redis = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Deploy the bundled redis.";
      };
      size = mkOption {
        type = types.str;
        default = "8Gi";
      };
    };
  };

  options.global.imageRegistry = mkOption {
    type = types.nullOr types.str;
    default = null;
  };

  config = {
    package = {
      name = "app";
      version = "2.0.0";
    };

    dependencies.redis = {
      package = ./redis.nix;
      inherit (cfg.redis) enable;
      values.persistence.size = cfg.redis.size;
    };

    resources.configmaps.${instance.name}.data = {
      image = if registry == null then "app:2.0.0" else "${registry}/app:2.0.0";
      redisHost = "${instance.name}-redis";
    };
  };
}
