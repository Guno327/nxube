# Multiple instances and standard labels (task 3.4).
{ lib, nxube }:
let
  render =
    modules:
    (nxube.evalRelease {
      modules = [
        {
          name = "demo";
          namespace = "apps";
        }
      ] ++ modules;
    }).config.rendered;
  redis = ../fixtures/packages/redis.nix;
  web = ../fixtures/packages/web.nix;
  find = kind: name: lib.findFirst (m: m.kind == kind && m.metadata.name == name) null;
in
{
  # Spec: the same package twice in one namespace, names from the instance names.
  testTwoInstancesInOneNamespace = {
    expr = map (m: "${m.kind}/${m.metadata.namespace}/${m.metadata.name}") (render [
      {
        instances.cache-a.package = redis;
        instances.cache-b = {
          package = redis;
          values.persistence.size = "2Gi";
        };
      }
    ]);
    expected = [
      "StatefulSet/apps/cache-a"
      "StatefulSet/apps/cache-b"
    ];
  };

  testTwoInstancesIndependentValues = {
    expr =
      map (m: (builtins.head m.spec.volumeClaimTemplates).spec.resources.requests.storage)
        (render [
          { instances.cache-a.package = redis; }
          {
            instances.cache-b = {
              package = redis;
              values.persistence.size = "2Gi";
            };
          }
        ]);
    expected = [
      "1Gi"
      "2Gi"
    ];
  };

  # Spec: standard labels on every resource.
  testStandardLabelsOnPackageResources = {
    expr = (find "StatefulSet" "cache-a" (render [ { instances.cache-a.package = redis; } ])).metadata.labels;
    expected = {
      "app.kubernetes.io/instance" = "cache-a";
      "app.kubernetes.io/name" = "redis";
      "app.kubernetes.io/version" = "7.4.0";
      "app.kubernetes.io/managed-by" = "nxube";
    };
  };

  testStandardLabelsOnReleaseResources = {
    expr = (find "ConfigMap" "settings" (render [ { resources.configmaps.settings = { }; } ])).metadata.labels;
    expected = {
      "app.kubernetes.io/instance" = "demo";
      "app.kubernetes.io/name" = "demo";
      "app.kubernetes.io/managed-by" = "nxube";
    };
  };

  testStandardLabelsReleaseVersion = {
    expr =
      (find "ConfigMap" "settings" (render [
        {
          version = "2026.12.4";
          resources.configmaps.settings = { };
        }
      ])).metadata.labels."app.kubernetes.io/version";
    expected = "2026.12.4";
  };

  # Spec: "unless the package overrides them".
  testStandardLabelsPackageOverride = {
    expr =
      (find "ConfigMap" "c" (render [
        {
          instances.x.package = {
            package = {
              name = "x";
              version = "1.0.0";
            };
            resources.configmaps.c.metadata.labels = {
              "app.kubernetes.io/name" = "custom";
              team = "payments";
            };
          };
        }
      ])).metadata.labels;
    expected = {
      "app.kubernetes.io/instance" = "x";
      "app.kubernetes.io/name" = "custom";
      "app.kubernetes.io/version" = "1.0.0";
      "app.kubernetes.io/managed-by" = "nxube";
      team = "payments";
    };
  };

  testStandardLabelsPackageOptOut = {
    expr =
      (find "ConfigMap" "c" (render [
        {
          instances.x.package = {
            package = {
              name = "x";
              version = "1.0.0";
              standardLabels = false;
            };
            resources.configmaps.c = { };
          };
        }
      ])).metadata ? labels;
    expected = false;
  };

  testStandardLabelsNotOnSelectors = {
    expr =
      (find "Deployment" "web" (render [
        {
          instances.web = {
            package = web;
            values.image = "i";
          };
        }
      ])).spec.selector.matchLabels;
    expected."app.kubernetes.io/name" = "web";
  };

  testLabelValueSanitised = {
    expr = map nxube.internal.labels.labelValue [
      "1.2.0+build.5"
      "-v1-"
      (lib.concatStrings (lib.replicate 70 "a"))
      "+++"
    ];
    expected = [
      "1.2.0_build.5"
      "v1"
      (lib.concatStrings (lib.replicate 63 "a"))
      ""
    ];
  };
}
