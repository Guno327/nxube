# Image inventory (task 4.7).
{ lib, nxube }:
let
  eval =
    modules:
    (nxube.evalRelease {
      modules = [
        {
          name = "demo";
          namespace = "apps";
        }
      ] ++ modules;
    }).config;
  pod = images: {
    spec = {
      restartPolicy = "OnFailure";
      initContainers = [
        {
          name = "init";
          image = builtins.head images;
        }
      ];
      containers = map (image: {
        name = "c";
        inherit image;
      }) (builtins.tail images);
    };
  };
  workloads = {
    resources.deployments.web.spec = {
      selector.matchLabels.a = "b";
      template = lib.recursiveUpdate (pod [ "busybox:1.37" "nginx:1.29" "quay.io/prometheus/statsd-exporter:v0.28" ]) {
        metadata.labels.a = "b";
        spec.restartPolicy = "Always";
      };
    };
    resources.cronjobs.report.spec = {
      schedule = "@daily";
      jobTemplate.spec.template = pod [ "busybox:1.37" "registry.k8s.io/kubectl:v1.36.0" ];
    };
  };
in
{
  # Spec: Deployment and CronJob images listed once, sorted, with registries.
  testInventoryListing = {
    expr = (eval [ workloads ]).imageInventory;
    expected = {
      images = [
        "busybox:1.37"
        "nginx:1.29"
        "quay.io/prometheus/statsd-exporter:v0.28"
        "registry.k8s.io/kubectl:v1.36.0"
      ];
      registries = [
        "docker.io"
        "quay.io"
        "registry.k8s.io"
      ];
    };
  };

  # Spec: the registry list is what an allowlisting proxy must allow, after mirrors.
  testInventoryRegistryMirror = {
    expr = (eval [
      workloads
      {
        images.registries = {
          "docker.io" = "registry.airgap";
          "registry.k8s.io" = "registry.airgap";
        };
      }
    ]).imageInventory;
    expected = {
      images = [
        "quay.io/prometheus/statsd-exporter:v0.28"
        "registry.airgap/kubectl:v1.36.0"
        "registry.airgap/library/busybox:1.37"
        "registry.airgap/library/nginx:1.29"
      ];
      registries = [
        "quay.io"
        "registry.airgap"
      ];
    };
  };

  testInventoryExtraImagesFromPackages = {
    expr =
      (eval [
        { images.registries."quay.io" = "registry.airgap"; }
        {
          extraImages = [ "alpine:3.22" ];
          instances.op.package = {
            package = {
              name = "op";
              version = "1";
            };
            extraImages = [ "quay.io/example/worker:2" ];
            dependencies.sub.package = {
              package = {
                name = "sub";
                version = "1";
              };
              extraImages = [ "alpine:3.22" ];
            };
          };
        }
      ]).imageInventory.images;
    expected = [
      "alpine:3.22"
      "registry.airgap/example/worker:2"
    ];
  };

  testInventoryIncludesTestPhase = {
    expr =
      (eval [
        {
          resources.pods.smoke = lib.mkMerge [
            (nxube.phase "test" { })
            {
              spec.containers = [
                {
                  name = "t";
                  image = "curlimages/curl:8.17";
                }
              ];
            }
          ];
        }
      ]).imageInventory.images;
    expected = [ "curlimages/curl:8.17" ];
  };

  testInventoryInMkReleases = {
    expr =
      let
        r = (nxube.mkReleases { shop = ../../examples/web-app/release.nix; }).shop;
      in
      {
        inherit (r) images registries;
      };
    expected = {
      images = [
        "registry.airgap/busybox:1.37"
        "registry.airgap/redis:7.4"
        "registry.airgap/shop/web-app:1.0.0"
      ];
      registries = [ "registry.airgap" ];
    };
  };

  # Docker Hub aliases and one-segment Docker Hub paths are the same image as
  # the bare name, for replacements, mirrors and the inventory.
  testDockerHubSpellingsReplaced = {
    expr =
      (eval [
        {
          images.replace.redis.newTag = "7.4.1";
          extraImages = [
            "redis:7"
            "docker.io/redis:7"
            "index.docker.io/library/redis:7"
            "registry-1.docker.io/redis:7"
          ];
        }
      ]).imageInventory;
    expected = {
      images = [ "docker.io/library/redis:7.4.1" ];
      registries = [ "docker.io" ];
    };
  };

  testDockerHubSpellingsMirrored = {
    expr =
      (eval [
        {
          images.registries."docker.io" = "registry.airgap";
          extraImages = [
            "redis:7"
            "docker.io/redis:7"
            "index.docker.io/library/redis:7"
            "docker.io/bitnami/redis:7"
          ];
        }
      ]).imageInventory;
    expected = {
      images = [
        "registry.airgap/bitnami/redis:7"
        "registry.airgap/library/redis:7"
      ];
      registries = [ "registry.airgap" ];
    };
  };

  # A mirror keyed by an alias applies to every Docker Hub spelling.
  testDockerHubAliasMirrorKey = {
    expr =
      (eval [
        {
          images.registries."index.docker.io" = "registry.airgap";
          extraImages = [
            "redis:7"
            "docker.io/redis:7"
          ];
        }
      ]).imageInventory.images;
    expected = [ "registry.airgap/library/redis:7" ];
  };

  # Without a rule, images keep their original spelling, but the same image is
  # listed once (the first spelling in sort order).
  testDockerHubSpellingsListedOnce = {
    expr =
      (eval [
        {
          extraImages = [
            "redis:7"
            "docker.io/redis:7"
            "index.docker.io/library/redis:7"
            "redis:7.4"
          ];
        }
      ]).imageInventory;
    expected = {
      images = [
        "docker.io/redis:7"
        "redis:7.4"
      ];
      registries = [ "docker.io" ];
    };
  };

  # Rendered pod specs: the replacement matches every spelling; unmatched
  # images are left as written.
  testDockerHubSpellingsInPods = {
    expr =
      map (c: c.image)
        (lib.findFirst (m: m.kind == "Pod") null
          (eval [
            {
              images.replace."docker.io/library/redis".newTag = "7.4.1";
              resources.pods.a.spec.containers = map (image: {
                name = "c";
                inherit image;
              }) [ "docker.io/redis:7" "index.docker.io/redis:7" "docker.io/nginx:1.29" ];
            }
          ]).rendered
        ).spec.containers;
    expected = [
      "docker.io/library/redis:7.4.1"
      "docker.io/library/redis:7.4.1"
      "docker.io/nginx:1.29"
    ];
  };

  # Keys that normalise to the same name may repeat with the same value.
  testDockerHubAliasKeysSameValue = {
    expr =
      (eval [
        {
          images.registries = {
            "docker.io" = "registry.airgap";
            "index.docker.io" = "registry.airgap";
          };
          images.replace = {
            redis.newTag = "7.4.1";
            "docker.io/redis".newTag = "7.4.1";
          };
          extraImages = [ "index.docker.io/redis:7" ];
        }
      ]).imageInventory.images;
    expected = [ "registry.airgap/library/redis:7.4.1" ];
  };
}
