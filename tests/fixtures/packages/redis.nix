# Test dependency package (task 3.3): declares a shared value.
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
  labels."app.kubernetes.io/name" = instance.name;
in
{
  options.values = {
    image = mkOption {
      type = types.str;
      default = "redis:7.4";
    };
    persistence.size = mkOption {
      type = types.str;
      default = "1Gi";
      description = "Size of the data volume.";
    };
  };

  options.global.imageRegistry = mkOption {
    type = types.nullOr types.str;
    default = null;
    description = "Registry to pull images from (shared value).";
  };

  config = {
    package = {
      name = "redis";
      version = "7.4.0";
    };
    resources.statefulsets.${instance.name}.spec = {
      serviceName = instance.name;
      selector.matchLabels = labels;
      template = {
        metadata.labels = labels;
        spec.containers = [
          {
            name = "redis";
            image = if registry == null then cfg.image else "${registry}/${cfg.image}";
          }
        ];
      };
      volumeClaimTemplates = [
        {
          metadata.name = "data";
          spec = {
            accessModes = [ "ReadWriteOnce" ];
            resources.requests.storage = cfg.persistence.size;
          };
        }
      ];
    };
  };
}
