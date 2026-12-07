# Example package: a stateless web application with a Service, an optional
# Ingress and an optional HorizontalPodAutoscaler. Depends on ../redis.
{
  config,
  lib,
  release,
  instance,
  nxube,
  ...
}:
let
  inherit (lib) types mkOption;
  cfg = config.values;
  registry = config.global.imageRegistry;
  selector = {
    "app.kubernetes.io/name" = "web-app";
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
      example = "web-app:1.0.0";
      description = "Application image, without the registry.";
    };
    replicas = mkOption {
      type = types.ints.positive;
      default = 2;
      description = "Number of pods (ignored when autoscaling is enabled).";
    };
    port = mkOption {
      type = types.port;
      default = 8080;
      description = "Port the application listens on.";
    };
    env = mkOption {
      type = types.attrsOf types.str;
      default = { };
      example = {
        LOG_LEVEL = "debug";
      };
      description = "Extra environment variables.";
    };
    ingress = {
      enable = lib.mkEnableOption "an Ingress for the application";
      host = mkOption {
        type = types.str;
        default = "${instance.name}.airgap";
        defaultText = lib.literalExpression ''"<instance>.airgap"'';
        description = "Host name the Ingress serves.";
      };
      className = mkOption {
        type = types.nullOr types.str;
        default = release.profile.features.ingress.className or null;
        defaultText = lib.literalMD "the cluster profile's ingress class";
        description = "IngressClass to use.";
      };
    };
    autoscaling = {
      enable = lib.mkEnableOption "a HorizontalPodAutoscaler";
      minReplicas = mkOption {
        type = types.ints.positive;
        default = 2;
        description = "Lower bound for the autoscaler.";
      };
      maxReplicas = mkOption {
        type = types.ints.positive;
        default = 10;
        description = "Upper bound for the autoscaler.";
      };
      targetCPU = mkOption {
        type = types.ints.between 1 100;
        default = 70;
        description = "Target average CPU utilisation, in percent.";
      };
    };
    tests = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Add a test Job (run by the `test` app) that requests the application's Service.";
      };
      image = mkOption {
        type = types.str;
        default = "busybox:1.37";
        description = "Image of the test Job, without the registry.";
      };
    };
    redis = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Deploy a Redis for the application, as the dependency `redis`.";
      };
      persistence = mkOption {
        type = types.bool;
        default = true;
        description = "Give Redis a persistent volume.";
      };
    };
  };

  config = {
    package = {
      name = "web-app";
      version = "1.0.0";
      description = "Stateless web application with an optional Redis";
      notes = lib.optionalString cfg.ingress.enable ''
        The application is served at http://${cfg.ingress.host}/.
      '';
    };

    # --8<-- [start:assertions]
    assertions = [
      {
        assertion = cfg.autoscaling.minReplicas <= cfg.autoscaling.maxReplicas;
        message = "autoscaling.minReplicas (${toString cfg.autoscaling.minReplicas}) must not exceed autoscaling.maxReplicas (${toString cfg.autoscaling.maxReplicas})";
      }
    ];
    # --8<-- [end:assertions]

    # The dependency is instance `<instance>-redis`, in the same namespace.
    # --8<-- [start:dependency]
    dependencies.redis = {
      package = ../redis/package.nix;
      inherit (cfg.redis) enable;
      values.persistence.enable = cfg.redis.persistence;
    };
    # --8<-- [end:dependency]

    resources = {
      deployments.${instance.name}.spec = {
        replicas = if cfg.autoscaling.enable then null else cfg.replicas;
        selector.matchLabels = selector;
        template = {
          metadata.labels = selector;
          spec.containers = [
            {
              name = "web-app";
              image = if registry == null then cfg.image else "${registry}/${cfg.image}";
              ports = [
                {
                  name = "http";
                  containerPort = cfg.port;
                }
              ];
              env = lib.mapAttrsToList (name: value: { inherit name value; }) (
                cfg.env // lib.optionalAttrs cfg.redis.enable { REDIS_URL = "redis://${instance.name}-redis:6379"; }
              );
              readinessProbe.httpGet = {
                path = "/";
                port = "http";
              };
            }
          ];
        };
      };

      services.${instance.name}.spec = {
        inherit selector;
        ports = [
          {
            name = "http";
            port = 80;
            targetPort = "http";
          }
        ];
      };

      # Test phase: run by `nix run .#<release>.test`, never by deploy.
      jobs = lib.mkIf cfg.tests.enable {
        "${instance.name}-test" = lib.mkMerge [
          (nxube.phase "test" { })
          {
            spec = {
              backoffLimit = 0;
              template.spec = {
                restartPolicy = "Never";
                containers = [
                  {
                    name = "test";
                    image = if registry == null then cfg.tests.image else "${registry}/${cfg.tests.image}";
                    command = [
                      "wget"
                      "-q"
                      "-O"
                      "/dev/null"
                      "http://${instance.name}/"
                    ];
                  }
                ];
              };
            };
          }
        ];
      };

      ingresses = lib.mkIf cfg.ingress.enable {
        ${instance.name}.spec = {
          ingressClassName = cfg.ingress.className;
          rules = [
            {
              inherit (cfg.ingress) host;
              http.paths = [
                {
                  path = "/";
                  pathType = "Prefix";
                  backend.service = {
                    name = instance.name;
                    port.name = "http";
                  };
                }
              ];
            }
          ];
        };
      };

      horizontalpodautoscalers = lib.mkIf cfg.autoscaling.enable {
        ${instance.name}.spec = {
          scaleTargetRef = {
            apiVersion = "apps/v1";
            kind = "Deployment";
            name = instance.name;
          };
          inherit (cfg.autoscaling) minReplicas maxReplicas;
          metrics = [
            {
              type = "Resource";
              resource = {
                name = "cpu";
                target = {
                  type = "Utilization";
                  averageUtilization = cfg.autoscaling.targetCPU;
                };
              };
            }
          ];
        };
      };
    };
  };
}
