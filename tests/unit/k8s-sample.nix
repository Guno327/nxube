# Generated schemas: a sample of built-in kinds evaluates against every
# shipped Kubernetes minor (task 2.3). Each value must render unchanged.
{ lib, nxube }:
let
  samples = {
    "io.k8s.api.apps.v1.Deployment" = {
      apiVersion = "apps/v1";
      kind = "Deployment";
      metadata = {
        name = "web";
        labels.app = "web";
      };
      spec = {
        replicas = 3;
        selector.matchLabels.app = "web";
        template = {
          metadata.labels.app = "web";
          spec.containers = [
            {
              name = "web";
              image = "nginx:1.29";
              ports = [ { containerPort = 80; } ];
              resources.limits = {
                cpu = "500m";
                memory = "256Mi";
              };
              readinessProbe.httpGet = {
                path = "/";
                port = "http";
              };
            }
          ];
        };
      };
    };
    "io.k8s.api.core.v1.Service" = {
      apiVersion = "v1";
      kind = "Service";
      metadata.name = "web";
      spec = {
        selector.app = "web";
        ports = [
          {
            port = 80;
            targetPort = 8080;
          }
          {
            name = "metrics";
            port = 9090;
            targetPort = "metrics";
          }
        ];
      };
    };
    "io.k8s.api.rbac.v1.ClusterRole" = {
      apiVersion = "rbac.authorization.k8s.io/v1";
      kind = "ClusterRole";
      metadata.name = "reader";
      rules = [
        {
          apiGroups = [ "" ];
          resources = [ "pods" ];
          verbs = [
            "get"
            "list"
          ];
        }
      ];
    };
    "io.k8s.api.batch.v1.CronJob" = {
      apiVersion = "batch/v1";
      kind = "CronJob";
      metadata.name = "backup";
      spec = {
        schedule = "0 3 * * *";
        jobTemplate.spec.template.spec = {
          restartPolicy = "OnFailure";
          containers = [
            {
              name = "backup";
              image = "busybox:1.37";
              args = [
                "sh"
                "-c"
                "echo backup"
              ];
            }
          ];
        };
      };
    };
    "io.k8s.api.networking.v1.Ingress" = {
      apiVersion = "networking.k8s.io/v1";
      kind = "Ingress";
      metadata.name = "web";
      spec.rules = [
        {
          host = "web.airgap";
          http.paths = [
            {
              path = "/";
              pathType = "Prefix";
              backend.service = {
                name = "web";
                port.number = 80;
              };
            }
          ];
        }
      ];
    };
  };

  render =
    s: def: value:
    let
      type = nxube.schema.toType { inherit (s) resolve; } { "$ref" = "#/definitions/${def}"; };
    in
    nxube.schema.stripNulls (
      builtins.fromJSON (
        builtins.toJSON
          (lib.evalModules {
            modules = [
              { options.v = lib.mkOption { inherit type; }; }
              { v = value; }
            ];
          }).config.v
      )
    );

  testsFor =
    minor:
    let
      s = nxube.schema.load (../../schemas + "/k8s-${minor}");
    in
    lib.mapAttrs' (
      def: value:
      lib.nameValuePair "testK8s${lib.replaceStrings [ "." ] [ "_" ] minor}_${lib.last (lib.splitString "." def)}" {
        expr = render s def value;
        expected = value;
      }
    ) samples;
in
testsFor "1.36"
// testsFor "1.35"
// {
  testK8sKindIndexDeployment = {
    expr = (nxube.schema.load ../../schemas/k8s-1.36).kinds."apps/v1/Deployment";
    expected = {
      group = "apps";
      version = "v1";
      kind = "Deployment";
      plural = "deployments";
      namespaced = true;
      definition = "io.k8s.api.apps.v1.Deployment";
    };
  };
  testK8sKindIndexClusterScoped = {
    expr = (nxube.schema.load ../../schemas/k8s-1.36).kinds."rbac.authorization.k8s.io/v1/ClusterRole".namespaced;
    expected = false;
  };
}
