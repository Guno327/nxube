# Benchmark release (task 2.9): about 30 built-in kinds with realistic content,
# including full pod specs (probes, resources, env, volumes, security context),
# which are the deepest schemas. Used by `nix run .#bench` and checked for
# correctness by checks.bench-release.
{ lib, nxube, ... }:
let
  labels = {
    app = "shop";
  };
  container = name: {
    inherit name;
    image = "registry.airgap/shop/${name}:1.4.2";
    imagePullPolicy = "IfNotPresent";
    args = [
      "--port=8080"
      "--log-format=json"
    ];
    ports = [
      {
        name = "http";
        containerPort = 8080;
      }
      {
        name = "metrics";
        containerPort = 9090;
      }
    ];
    env = [
      {
        name = "LOG_LEVEL";
        value = "info";
      }
      {
        name = "DB_PASSWORD";
        valueFrom.secretKeyRef = {
          name = "shop-db";
          key = "password";
        };
      }
      {
        name = "POD_IP";
        valueFrom.fieldRef.fieldPath = "status.podIP";
      }
    ];
    envFrom = [ { configMapRef.name = "shop-config"; } ];
    resources = {
      requests = {
        cpu = "250m";
        memory = "256Mi";
      };
      limits = {
        cpu = 1;
        memory = "512Mi";
      };
    };
    readinessProbe = {
      httpGet = {
        path = "/ready";
        port = "http";
      };
      periodSeconds = 5;
    };
    livenessProbe = {
      tcpSocket.port = 8080;
      initialDelaySeconds = 10;
    };
    securityContext = {
      runAsNonRoot = true;
      readOnlyRootFilesystem = true;
      allowPrivilegeEscalation = false;
      capabilities.drop = [ "ALL" ];
    };
    volumeMounts = [
      {
        name = "config";
        mountPath = "/etc/shop";
        readOnly = true;
      }
      {
        name = "tmp";
        mountPath = "/tmp";
      }
    ];
  };
  podSpec = name: {
    serviceAccountName = "shop";
    securityContext = {
      fsGroup = 1000;
      seccompProfile.type = "RuntimeDefault";
    };
    initContainers = [
      {
        name = "migrate";
        image = "registry.airgap/shop/migrate:1.4.2";
        command = [ "/migrate" ];
      }
    ];
    containers = [ (container name) ];
    volumes = [
      {
        name = "config";
        configMap.name = "shop-config";
      }
      {
        name = "tmp";
        emptyDir.sizeLimit = "64Mi";
      }
    ];
    affinity.podAntiAffinity.preferredDuringSchedulingIgnoredDuringExecution = [
      {
        weight = 100;
        podAffinityTerm = {
          topologyKey = "kubernetes.io/hostname";
          labelSelector.matchLabels = labels;
        };
      }
    ];
    tolerations = [
      {
        key = "dedicated";
        operator = "Equal";
        value = "shop";
        effect = "NoSchedule";
      }
    ];
  };
  template = name: {
    metadata.labels = labels // {
      component = name;
    };
    spec = podSpec name;
  };
  selector.matchLabels = labels;
in
{
  name = "bench";
  namespace = "shop";

  resources = {
    namespaces.shop.metadata.labels."pod-security.kubernetes.io/enforce" = "restricted";
    serviceaccounts.shop = { };
    roles.shop.rules = [
      {
        apiGroups = [ "" ];
        resources = [ "configmaps" ];
        verbs = [ "get" "list" "watch" ];
      }
    ];
    rolebindings.shop = {
      roleRef = {
        apiGroup = "rbac.authorization.k8s.io";
        kind = "Role";
        name = "shop";
      };
      subjects = [
        {
          kind = "ServiceAccount";
          name = "shop";
        }
      ];
    };
    clusterroles.shop-reader.rules = [
      {
        apiGroups = [ "" ];
        resources = [ "nodes" ];
        verbs = [ "get" ];
      }
    ];
    clusterrolebindings.shop-reader = {
      roleRef = {
        apiGroup = "rbac.authorization.k8s.io";
        kind = "ClusterRole";
        name = "shop-reader";
      };
      subjects = [
        {
          kind = "ServiceAccount";
          name = "shop";
          namespace = "shop";
        }
      ];
    };
    configmaps.shop-config.data = {
      LOG_LEVEL = "info";
      FEATURES = "a,b,c";
    };
    secrets.shop-db = {
      type = "Opaque";
      stringData.password = nxube.secretRef { file = "/run/secrets/shop-db"; };
    };
    persistentvolumeclaims.shop-data.spec = {
      accessModes = [ "ReadWriteOnce" ];
      resources.requests.storage = "10Gi";
      storageClassName = "csi-rawfile-default";
    };
    services.shop.spec = {
      selector = labels;
      ports = [
        {
          name = "http";
          port = 80;
          targetPort = "http";
        }
      ];
    };
    deployments.shop-api.spec = {
      replicas = 3;
      inherit selector;
      strategy.rollingUpdate = {
        maxSurge = "25%";
        maxUnavailable = 0;
      };
      template = template "api";
    };
    statefulsets.shop-db.spec = {
      serviceName = "shop";
      inherit selector;
      template = template "db";
      volumeClaimTemplates = [
        {
          metadata.name = "data";
          spec = {
            accessModes = [ "ReadWriteOnce" ];
            resources.requests.storage = "5Gi";
          };
        }
      ];
    };
    daemonsets.shop-agent.spec = {
      inherit selector;
      template = template "agent";
    };
    replicasets.shop-legacy.spec = {
      inherit selector;
      template = template "legacy";
    };
    jobs.shop-migrate.spec = {
      backoffLimit = 2;
      template = lib.recursiveUpdate (template "migrate") { spec.restartPolicy = "Never"; };
    };
    cronjobs.shop-report.spec = {
      schedule = "0 2 * * *";
      jobTemplate.spec.template = lib.recursiveUpdate (template "report") {
        spec.restartPolicy = "OnFailure";
      };
    };
    pods.shop-debug.spec = podSpec "debug";
    ingresses.shop.spec = {
      ingressClassName = "ck-ingress";
      tls = [
        {
          hosts = [ "shop.airgap" ];
          secretName = "shop-tls";
        }
      ];
      rules = [
        {
          host = "shop.airgap";
          http.paths = [
            {
              path = "/";
              pathType = "Prefix";
              backend.service = {
                name = "shop";
                port.name = "http";
              };
            }
          ];
        }
      ];
    };
    ingressclasses.ck-ingress.spec.controller = "io.cilium/ingress-controller";
    networkpolicies.shop.spec = {
      podSelector.matchLabels = labels;
      policyTypes = [ "Ingress" ];
      ingress = [ { from = [ { podSelector.matchLabels = labels; } ]; } ];
    };
    horizontalpodautoscalers.shop-api.spec = {
      scaleTargetRef = {
        apiVersion = "apps/v1";
        kind = "Deployment";
        name = "shop-api";
      };
      minReplicas = 3;
      maxReplicas = 10;
      metrics = [
        {
          type = "Resource";
          resource = {
            name = "cpu";
            target = {
              type = "Utilization";
              averageUtilization = 70;
            };
          };
        }
      ];
    };
    poddisruptionbudgets.shop-api.spec = {
      minAvailable = 2;
      inherit selector;
    };
    priorityclasses.shop-high = {
      value = 1000000;
      description = "Shop workloads";
    };
    storageclasses.shop-fast = {
      provisioner = "rawfile.csi.openebs.io";
      volumeBindingMode = "WaitForFirstConsumer";
    };
    limitranges.shop.spec.limits = [
      {
        type = "Container";
        default.cpu = "500m";
        defaultRequest.cpu = "100m";
      }
    ];
    resourcequotas.shop.spec.hard = {
      "requests.cpu" = "8";
      "limits.memory" = "16Gi";
    };
    leases.shop-leader.spec.holderIdentity = "shop-api-0";
    runtimeclasses.gvisor.handler = "runsc";
    validatingwebhookconfigurations.shop.webhooks = [
      {
        name = "validate.shop.airgap";
        admissionReviewVersions = [ "v1" ];
        sideEffects = "None";
        clientConfig.service = {
          namespace = "shop";
          name = "shop";
          path = "/validate";
        };
        rules = [
          {
            apiGroups = [ "apps" ];
            apiVersions = [ "v1" ];
            operations = [ "CREATE" ];
            resources = [ "deployments" ];
          }
        ];
      }
    ];
    validatingadmissionpolicies.shop-replicas.spec = {
      failurePolicy = "Fail";
      matchConstraints.resourceRules = [
        {
          apiGroups = [ "apps" ];
          apiVersions = [ "v1" ];
          operations = [ "CREATE" "UPDATE" ];
          resources = [ "deployments" ];
        }
      ];
      validations = [ { expression = "object.spec.replicas <= 10"; } ];
    };
    podtemplates.shop-template.template = template "template";
  };
}
