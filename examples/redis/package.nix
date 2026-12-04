# Example package: a single-node Redis with an optional persistent volume.
{
  config,
  lib,
  release,
  instance,
  ...
}:
let
  inherit (lib) types mkOption;
  cfg = config.values;
  registry = config.global.imageRegistry;
  selector = {
    "app.kubernetes.io/name" = "redis";
    "app.kubernetes.io/instance" = instance.name;
  };
in
{
  options.global.imageRegistry = mkOption {
    type = types.nullOr types.str;
    default = null;
    example = "registry.airgap";
    description = "Registry to pull images from, shared by every package in the release.";
  };

  options.values = {
    image = mkOption {
      type = types.str;
      default = "redis:7.4";
      description = "Redis image, without the registry.";
    };
    resources = mkOption {
      type = types.attrsOf (types.attrsOf types.str);
      default.requests = {
        cpu = "100m";
        memory = "128Mi";
      };
      description = "Container resource requests and limits.";
    };
    persistence = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Keep data on a PersistentVolumeClaim instead of an emptyDir.";
      };
      size = mkOption {
        type = types.str;
        default = "1Gi";
        description = "Size of the data volume.";
      };
      storageClass = mkOption {
        type = types.nullOr types.str;
        default = release.profile.features.localStorage.storageClass or null;
        defaultText = lib.literalMD "the cluster profile's local storage class";
        description = "StorageClass of the data volume (`null`: the cluster default).";
      };
    };
  };

  config = {
    package = {
      name = "redis";
      version = "7.4.0";
      description = "Single-node Redis";
      notes = ''
        Redis is reachable in the cluster at ${instance.name}.${instance.namespace}.svc:6379.
      '';
    };

    resources = {
      services.${instance.name}.spec = {
        clusterIP = "None";
        inherit selector;
        ports = [
          {
            name = "redis";
            port = 6379;
            targetPort = "redis";
          }
        ];
      };

      persistentvolumeclaims = lib.mkIf cfg.persistence.enable {
        "${instance.name}-data".spec = {
          accessModes = [ "ReadWriteOnce" ];
          storageClassName = cfg.persistence.storageClass;
          resources.requests.storage = cfg.persistence.size;
        };
      };

      statefulsets.${instance.name}.spec = {
        serviceName = instance.name;
        replicas = 1;
        selector.matchLabels = selector;
        template = {
          metadata.labels = selector;
          spec = {
            securityContext = {
              runAsNonRoot = true;
              runAsUser = 999;
              fsGroup = 999;
            };
            containers = [
              {
                name = "redis";
                image = if registry == null then cfg.image else "${registry}/${cfg.image}";
                args = [ "--appendonly" "yes" ];
                ports = [
                  {
                    name = "redis";
                    containerPort = 6379;
                  }
                ];
                readinessProbe.exec.command = [ "redis-cli" "ping" ];
                inherit (cfg) resources;
                volumeMounts = [
                  {
                    name = "data";
                    mountPath = "/data";
                  }
                ];
              }
            ];
            volumes = [
              (
                if cfg.persistence.enable then
                  {
                    name = "data";
                    persistentVolumeClaim.claimName = "${instance.name}-data";
                  }
                else
                  {
                    name = "data";
                    emptyDir = { };
                  }
              )
            ];
          };
        };
      };
    };
  };
}
