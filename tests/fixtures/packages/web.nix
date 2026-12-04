# Test package (task 3.1): typed values with defaults, a required value,
# conditional and iterated resources, release/instance arguments, helpers.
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
  helpers = import ./helpers.nix { inherit lib; };
  labels = helpers.selectorLabels instance.name;
in
{

  options.values = {
    image = mkOption {
      type = types.str;
      description = "Container image.";
    };
    replicas = mkOption {
      type = types.ints.positive;
      default = 1;
      description = "Number of pods.";
    };
    ports = mkOption {
      type = types.attrsOf types.port;
      default.http = 80;
      description = "Ports to expose, one Service each.";
    };
    ingress = {
      enable = lib.mkEnableOption "an Ingress";
      host = mkOption {
        type = types.str;
        default = "${instance.name}.airgap";
        description = "Ingress host name.";
      };
    };
  };

  config.package = {
    name = "web";
    version = "1.2.0";
    description = "A minimal web server";
  };

  config.resources = {
    deployments.${instance.name}.spec = {
      inherit (cfg) replicas;
      selector.matchLabels = labels;
      template = {
        metadata.labels = labels;
        spec.containers = [
          {
            name = "web";
            inherit (cfg) image;
            ports = helpers.containerPorts cfg.ports;
          }
        ];
      };
    };

    services = lib.mapAttrs' (
      name: port:
      lib.nameValuePair "${instance.name}-${name}" {
        spec = {
          selector = labels;
          ports = [
            {
              inherit name port;
              targetPort = name;
            }
          ];
        };
      }
    ) cfg.ports;

    ingresses = lib.mkIf cfg.ingress.enable {
      ${instance.name}.spec.rules = [
        {
          inherit (cfg.ingress) host;
          http.paths = [
            {
              path = "/";
              pathType = "Prefix";
              backend.service = {
                name = "${instance.name}-http";
                port.name = "http";
              };
            }
          ];
        }
      ];
    };

    configmaps."${instance.name}-info".data = {
      release = release.name;
      inherit (release) kubernetesMinor;
      instance = instance.name;
      namespace = instance.namespace;
    };
  };
}
