# Typed resources, registry naming and namespace handling (task 2.4).
{ lib, nxube }:
let
  render = modules: (nxube.evalRelease { inherit modules; }).config.rendered;
  # Labels are tested in labels.nix; keep manifests minimal here.
  base = {
    name = "demo";
    namespace = "apps";
    standardLabels = false;
  };
  deployment = {
    spec = {
      replicas = 3;
      selector.matchLabels.app = "web";
      template = {
        metadata.labels.app = "web";
        spec.containers = [
          {
            name = "web";
            image = "nginx:1.29";
          }
        ];
      };
    };
  };
  reg = nxube.registries."1.36";
in
{
  testResourceTypedDeployment = {
    expr = render [
      base
      { resources.deployments.web = deployment; }
    ];
    expected = [
      (lib.recursiveUpdate deployment {
        apiVersion = "apps/v1";
        kind = "Deployment";
        metadata = {
          name = "web";
          namespace = "apps";
        };
      })
    ];
  };

  testResourceNamespaceInherited = {
    expr = (builtins.head (render [ base { resources.configmaps.settings.data.a = "1"; } ])).metadata;
    expected = {
      name = "settings";
      namespace = "apps";
    };
  };

  testResourceNamespaceExplicitWins = {
    expr = (builtins.head (render [
      base
      { resources.configmaps.settings.metadata.namespace = "other"; }
    ])).metadata.namespace;
    expected = "other";
  };

  testResourceExplicitNameWins = {
    expr = (builtins.head (render [
      base
      { resources.configmaps.settings.metadata.name = "settings-v2"; }
    ])).metadata.name;
    expected = "settings-v2";
  };

  testResourceClusterScopedHasNoNamespace = {
    expr = builtins.head (render [
      base
      {
        resources.clusterroles.reader.rules = [
          {
            apiGroups = [ "" ];
            resources = [ "pods" ];
            verbs = [ "get" ];
          }
        ];
      }
    ]);
    expected = {
      apiVersion = "rbac.authorization.k8s.io/v1";
      kind = "ClusterRole";
      metadata.name = "reader";
      rules = [
        {
          apiGroups = [ "" ];
          resources = [ "pods" ];
          verbs = [ "get" ];
        }
      ];
    };
  };

  testResourceClusterScopedExplicitNamespaceStripped = {
    expr = (builtins.head (render [
      base
      { resources.clusterroles.reader.metadata.namespace = "apps"; }
    ])).metadata;
    expected.name = "reader";
  };

  testResourceOlderApiVersionUsesItsSchema = {
    expr = (builtins.head (render [
      base
      {
        resources.horizontalpodautoscalers.web = {
          apiVersion = "autoscaling/v1";
          spec = {
            scaleTargetRef = {
              kind = "Deployment";
              name = "web";
            };
            maxReplicas = 5;
            targetCPUUtilizationPercentage = 80;
          };
        };
      }
    ])).spec.targetCPUUtilizationPercentage;
    expected = 80;
  };

  # A priority wrapper on apiVersion still selects that version's schema.
  testResourceApiVersionPriorityWrappers =
    let
      hpa = apiVersion: {
        resources.horizontalpodautoscalers.web = {
          inherit apiVersion;
          spec = {
            scaleTargetRef = {
              kind = "Deployment";
              name = "web";
            };
            maxReplicas = 5;
            targetCPUUtilizationPercentage = 80;
          };
        };
      };
      versionOf = modules: (builtins.head (render ([ base ] ++ modules))).apiVersion;
    in
    {
      expr = {
        force = versionOf [ (hpa (lib.mkForce "autoscaling/v1")) ];
        default = versionOf [ (hpa (lib.mkDefault "autoscaling/v1")) ];
        ifTrue = versionOf [ (hpa (lib.mkIf true "autoscaling/v1")) ];
        # With the only apiVersion definition disabled, the preferred version
        # is used (its schema has no targetCPUUtilizationPercentage).
        ifFalse = (builtins.head (render [
          base
          {
            resources.horizontalpodautoscalers.web = {
              apiVersion = lib.mkIf false "autoscaling/v1";
              spec = {
                scaleTargetRef = {
                  kind = "Deployment";
                  name = "web";
                };
                maxReplicas = 5;
              };
            };
          }
        ])).apiVersion;
        overridden = versionOf [
          (hpa (lib.mkDefault "autoscaling/v2"))
          { resources.horizontalpodautoscalers.web.apiVersion = "autoscaling/v1"; }
        ];
      };
      expected = {
        force = "autoscaling/v1";
        default = "autoscaling/v1";
        ifTrue = "autoscaling/v1";
        ifFalse = "autoscaling/v2";
        overridden = "autoscaling/v1";
      };
    };

  # A priority wrapper on metadata merges with the name and namespace
  # defaults: mkDefault keeps its labels, mkForce keeps the defaults.
  testResourceMetadataPriorityWrappers =
    let
      metadataOf =
        modules: (builtins.head (render ([ base ] ++ modules))).metadata;
      cm = metadata: { resources.configmaps.web = { inherit metadata; }; };
    in
    {
      expr = {
        default = metadataOf [ (cm (lib.mkDefault { labels.tier = "web"; annotations.a = "b"; })) ];
        force = metadataOf [ (cm (lib.mkForce { labels.tier = "web"; })) ];
        forceNamed = metadataOf [ (cm (lib.mkForce { name = "front"; namespace = "other"; })) ];
        # mkForce still discards other metadata definitions, as usual.
        forceWins = metadataOf [
          (cm (lib.mkForce { labels.tier = "web"; }))
          (cm { annotations.a = "b"; })
        ];
        # A plain definition still beats a mkDefault one.
        defaultLoses = metadataOf [
          (cm (lib.mkMerge [ (lib.mkDefault { labels.tier = "web"; }) { annotations.a = "b"; } ]))
        ];
        # Wrapped definitions that all vanish, or that only reach the
        # option-default priority, leave the defaults in place.
        ifFalse = metadataOf [ (cm (lib.mkIf false { labels.tier = "web"; })) ];
        mergeIfFalse = metadataOf [ (cm (lib.mkMerge [ (lib.mkIf false { labels.tier = "web"; }) ])) ];
        optionDefault = metadataOf [ (cm (lib.mkOverride 1500 { labels.tier = "web"; })) ];
        clusterScoped =
          (builtins.head (render [
            base
            { resources.clusterroles.reader.metadata = lib.mkForce { labels.tier = "web"; }; }
          ])).metadata;
      };
      expected = {
        default = {
          name = "web";
          namespace = "apps";
          labels.tier = "web";
          annotations.a = "b";
        };
        force = {
          name = "web";
          namespace = "apps";
          labels.tier = "web";
        };
        forceNamed = {
          name = "front";
          namespace = "other";
        };
        forceWins = {
          name = "web";
          namespace = "apps";
          labels.tier = "web";
        };
        defaultLoses = {
          name = "web";
          namespace = "apps";
          annotations.a = "b";
        };
        ifFalse = {
          name = "web";
          namespace = "apps";
        };
        mergeIfFalse = {
          name = "web";
          namespace = "apps";
        };
        optionDefault = {
          name = "web";
          namespace = "apps";
        };
        clusterScoped = {
          name = "reader";
          labels.tier = "web";
        };
      };
    };

  # Same inside a package, where an overridable metadata is natural.
  testResourceMetadataMkDefaultInPackage = {
    expr =
      (builtins.head (render [
        base
        {
          instances.a.package =
            { instance, lib, ... }:
            {
              package = {
                name = "p";
                version = "1";
              };
              resources.configmaps.${instance.name}.metadata = lib.mkDefault {
                annotations."example.com/owner" = "team";
              };
            };
        }
      ])).metadata.annotations;
    expected."example.com/owner" = "team";
  };

  # A null namespace is fine on a cluster-scoped kind (it never has one).
  testResourceClusterScopedNullNamespace = {
    expr =
      (builtins.head (render [
        base
        { resources.clusterroles.reader.metadata.namespace = null; }
      ])).metadata;
    expected.name = "reader";
  };

  # kind under mkDefault loses to the option's kind; an equal mkForce is fine.
  testResourceKindPriorityWrappers = {
    expr = map (kind: (builtins.head (render [ base { resources.configmaps.web = { inherit kind; }; } ])).kind) [
      (lib.mkDefault "Secret")
      (lib.mkForce "ConfigMap")
    ];
    expected = [
      "ConfigMap"
      "ConfigMap"
    ];
  };

  testRegistrySharedPluralCoreIsBare = {
    expr = {
      core = reg.events.preferredApiVersion;
      qualified = reg."events.events.k8s.io".preferredApiVersion;
    };
    expected = {
      core = "v1";
      qualified = "events.k8s.io/v1";
    };
  };

  testRegistryPreferredVersionIsNewestStable = {
    expr = reg.horizontalpodautoscalers.preferredApiVersion;
    expected = "autoscaling/v2";
  };

  testRegistryVersionOrdering = {
    expr =
      let
        inherit (nxube.internal.registry) versionKey;
      in
      lib.sort (a: b: lib.compareLists lib.compare (versionKey a) (versionKey b) > 0) [
        "v1beta1"
        "v1"
        "v2alpha1"
        "v2"
        "v1alpha1"
        "v2beta2"
      ];
    expected = [
      "v2"
      "v1"
      "v2beta2"
      "v1beta1"
      "v2alpha1"
      "v1alpha1"
    ];
  };

  testResourceMultipleKinds = {
    expr = map (m: m.kind) (render [
      base
      {
        resources.services.web.spec.ports = [ { port = 80; } ];
        resources.serviceaccounts.web = { };
      }
    ]);
    expected = [
      "ServiceAccount"
      "Service"
    ];
  };
}
