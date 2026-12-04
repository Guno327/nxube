# A package: typed values in, Kubernetes resources out.
{
  config,
  lib,
  instance,
  ...
}:
let
  inherit (lib) types mkOption;
  cfg = config.values;
  selector = {
    "app.kubernetes.io/name" = "hello";
    "app.kubernetes.io/instance" = instance.name;
  };
in
{
  options.values = {
    image = mkOption {
      type = types.str;
      default = "nginx:1.29";
      description = "Container image.";
    };
    replicas = mkOption {
      type = types.ints.positive;
      default = 1;
      description = "Number of pods.";
    };
    message = mkOption {
      type = types.str;
      description = "Page served at /.";
    };
  };

  config = {
    package = {
      name = "hello";
      version = "0.1.0";
      description = "Serves a static page";
      notes = ''
        Try: kubectl -n ${instance.namespace} port-forward svc/${instance.name} 8080:80
      '';
    };

    resources = {
      configmaps."${instance.name}-page".data."index.html" = cfg.message;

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

      deployments.${instance.name}.spec = {
        inherit (cfg) replicas;
        selector.matchLabels = selector;
        template = {
          metadata.labels = selector;
          spec = {
            containers = [
              {
                name = "web";
                inherit (cfg) image;
                ports = [
                  {
                    name = "http";
                    containerPort = 80;
                  }
                ];
                volumeMounts = [
                  {
                    name = "page";
                    mountPath = "/usr/share/nginx/html";
                  }
                ];
              }
            ];
            volumes = [
              {
                name = "page";
                configMap.name = "${instance.name}-page";
              }
            ];
          };
        };
      };
    };
  };
}
