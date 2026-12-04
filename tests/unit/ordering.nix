# Deterministic, apply-safe ordering and null stripping (task 4.1).
{ lib, nxube }:
let
  eval =
    modules:
    (nxube.evalRelease {
      modules = [
        {
          name = "demo";
          namespace = "apps";
          standardLabels = false;
        }
      ] ++ modules;
    }).config;
  ids = ms: map (m: "${m.kind}/${m.metadata.name}") ms;
  job = {
    spec.template.spec = {
      restartPolicy = "Never";
      containers = [
        {
          name = "j";
          image = "busybox:1.37";
        }
      ];
    };
  };
in
{
  # Spec: CRD before its custom resource, whatever the definition order.
  testOrderCrdBeforeCustomResource = {
    expr = ids (nxube.evalRelease {
      modules = [
        ../../examples/resources/crds.nix
        { resources.configmaps.z = { }; }
      ];
    }).config.rendered;
    expected = [
      "CustomResourceDefinition/certificates.cert-manager.io"
      "ConfigMap/z"
      "Certificate/web-tls"
    ];
  };

  testOrderKindRank = {
    expr = ids (eval [
      {
        resources = {
          validatingwebhookconfigurations.hook.webhooks = [ ];
          ingresses.web = { };
          deployments.web.spec = {
            selector.matchLabels.a = "b";
            template.metadata.labels.a = "b";
            template.spec.containers = [ { name = "c"; } ];
          };
          services.web = { };
          secrets.web = { };
          configmaps.web = { };
          rolebindings.web.roleRef = {
            apiGroup = "rbac.authorization.k8s.io";
            kind = "Role";
            name = "web";
          };
          roles.web = { };
          clusterroles.web = { };
          serviceaccounts.web = { };
          storageclasses.fast.provisioner = "x";
          namespaces.apps = { };
        };
      }
    ]).rendered;
    expected = [
      "Namespace/apps"
      "StorageClass/fast"
      "ServiceAccount/web"
      "ClusterRole/web"
      "Role/web"
      "RoleBinding/web"
      "ConfigMap/web"
      "Secret/web"
      "Service/web"
      "Deployment/web"
      "Ingress/web"
      "ValidatingWebhookConfiguration/hook"
    ];
  };

  testOrderNamespaceThenName = {
    expr = map (m: "${m.metadata.namespace}/${m.metadata.name}") (eval [
      {
        manifests = map (
          x:
          {
            apiVersion = "v1";
            kind = "ConfigMap";
            metadata = x;
          }
        ) [
          {
            namespace = "b";
            name = "a";
          }
          {
            namespace = "a";
            name = "z";
          }
          {
            namespace = "a";
            name = "b";
          }
        ];
      }
    ]).rendered;
    expected = [
      "a/b"
      "a/z"
      "b/a"
    ];
  };

  # Phase first, then weight (which overrides the kind order), then kind.
  testOrderWeightOverridesKind = {
    expr = ids (eval [
      {
        resources = {
          configmaps.late = nxube.phase "main" { weight = 5; };
          deployments.early = lib.mkMerge [
            (nxube.phase "main" { weight = -5; })
            {
              spec = {
                selector.matchLabels.a = "b";
                template.metadata.labels.a = "b";
                template.spec.containers = [ { name = "c"; } ];
              };
            }
          ];
          configmaps.normal = { };
          jobs.migrate = lib.mkMerge [
            job
            (nxube.phase "pre-deploy" { weight = 10; })
          ];
          jobs.smoke = lib.mkMerge [
            job
            (nxube.phase "test" { })
          ];
        };
      }
    ]).rendered;
    expected = [
      "Job/migrate"
      "Deployment/early"
      "ConfigMap/normal"
      "ConfigMap/late"
      "Job/smoke"
    ];
  };

  testOrderUnknownKindsAfterBuiltins = {
    expr = map (m: m.kind) (eval [
      {
        manifests = [
          {
            apiVersion = "example.com/v1";
            kind = "Zebra";
            metadata.name = "z";
          }
          {
            apiVersion = "example.com/v1";
            kind = "Aardvark";
            metadata.name = "a";
          }
          {
            apiVersion = "v1";
            kind = "Service";
            metadata.name = "s";
          }
        ];
        crds = map (kind: nxube.crd.declare {
          group = "example.com";
          inherit kind;
          plural = lib.toLower kind + "s";
          versions = [ "v1" ];
        }) [ "Zebra" "Aardvark" ];
      }
    ]).rendered;
    expected = [
      "Service"
      "Aardvark"
      "Zebra"
    ];
  };

  testNullsStripped = {
    expr = builtins.head (eval [
      {
        resources.services.web.spec = {
          type = null;
          ports = [
            {
              port = 80;
              name = null;
            }
          ];
        };
      }
    ]).rendered;
    expected = {
      apiVersion = "v1";
      kind = "Service";
      metadata = {
        name = "web";
        namespace = "apps";
      };
      spec.ports = [ { port = 80; } ];
    };
  };

  testPhasedKeepsOrder = {
    expr = ids (eval [
      {
        resources.services.b = { };
        resources.configmaps.a = { };
      }
    ]).phased.main;
    expected = [
      "ConfigMap/a"
      "Service/b"
    ];
  };
}
