# Example package: an API server whose credentials are read at deploy time
# (docs: Secrets). The rendered Secret holds references, never the values.
{
  config,
  lib,
  instance,
  nxube,
  ...
}:
let
  inherit (lib) types mkOption;
  cfg = config.values;
  selector = {
    "app.kubernetes.io/name" = "api";
    "app.kubernetes.io/instance" = instance.name;
  };
in
{
  options.values = {
    image = mkOption {
      type = types.str;
      default = "busybox:1.37";
      description = "Container image.";
    };
    databasePasswordFile = mkOption {
      type = types.str;
      example = "/run/secrets/api-db-password";
      description = ''
        Absolute path of a file holding the database password, on the machine
        that runs the deploy app. Read at deploy time; never copied to the store.
      '';
    };
    tokenEnv = mkOption {
      type = types.str;
      default = "API_TOKEN";
      description = "Environment variable holding the API token when the deploy app runs.";
    };
  };

  config = {
    package = {
      name = "api";
      version = "1.0.0";
      description = "API server with deploy-time credentials";
    };

    resources = {
      # References instead of values: `data` gets the base64 of the file or
      # variable, `stringData` the contents as they are.
      secrets.${instance.name} = {
        data.db-password = nxube.secretRef { file = cfg.databasePasswordFile; };
        stringData.api-token = nxube.secretRef { env = cfg.tokenEnv; };
      };

      deployments.${instance.name}.spec = {
        selector.matchLabels = selector;
        template = {
          metadata = {
            labels = selector;
            # Rolls the pods when a reference changes (not when the value
            # behind the same reference does).
            annotations = nxube.configChecksum [ config.resources.secrets.${instance.name} ];
          };
          spec.containers = [
            {
              name = "api";
              inherit (cfg) image;
              command = [
                "sh"
                "-c"
                "echo \"token: \${#API_TOKEN} characters\"; exec sleep infinity"
              ];
              env = [
                {
                  name = "API_TOKEN";
                  valueFrom.secretKeyRef = {
                    name = instance.name;
                    key = "api-token";
                  };
                }
              ];
              volumeMounts = [
                {
                  name = "credentials";
                  mountPath = "/run/credentials";
                  readOnly = true;
                }
              ];
            }
          ];
          spec.volumes = [
            {
              name = "credentials";
              secret = {
                secretName = instance.name;
                items = [
                  {
                    key = "db-password";
                    path = "db-password";
                  }
                ];
              };
            }
          ];
        };
      };
    };
  };
}
