# A release with typed resources (docs: Resources).
{
  name = "hello";
  namespace = "hello";

  resources = {
    # resources.<plural>.<name>: apiVersion, kind, metadata.name and (for
    # namespaced kinds) metadata.namespace are filled in.
    configmaps.hello-config.data.GREETING = "Hello from nxube";

    deployments.hello.spec = {
      replicas = 2;
      selector.matchLabels.app = "hello";
      template = {
        metadata.labels.app = "hello";
        spec.containers = [
          {
            name = "hello";
            image = "nginx:1.29";
            ports = [
              {
                name = "http";
                containerPort = 80;
              }
            ];
            envFrom = [ { configMapRef.name = "hello-config"; } ];
            resources.limits = {
              cpu = "250m"; # quantities: strings or numbers
              memory = "128Mi";
            };
          }
        ];
      };
    };

    services.hello.spec = {
      selector.app = "hello";
      ports = [
        {
          port = 80;
          targetPort = "http"; # int-or-string
        }
      ];
    };

    # Cluster-scoped: rendered without a namespace.
    clusterroles.hello-reader.rules = [
      {
        apiGroups = [ "" ];
        resources = [ "configmaps" ];
        verbs = [ "get" ];
      }
    ];

    # An older API version validates against that version's schema.
    horizontalpodautoscalers.hello = {
      apiVersion = "autoscaling/v1";
      spec = {
        scaleTargetRef = {
          apiVersion = "apps/v1";
          kind = "Deployment";
          name = "hello";
        };
        minReplicas = 2;
        maxReplicas = 5;
        targetCPUUtilizationPercentage = 75;
      };
    };
  };
}
