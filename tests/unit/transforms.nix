# Release-wide labels, annotations and image rewrites (task 3.12).
{ lib, nxube }:
let
  inherit (nxube.internal) transforms;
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
  sel."app" = "w";
  pod = images: {
    metadata.labels = sel;
    spec.containers = lib.imap0 (i: image: {
      name = "c${toString i}";
      inherit image;
    }) images;
  };
  # One of each workload kind, from a package so the transform covers instances.
  workloads = {
    instances.w.package = {
      package = {
        name = "w";
        version = "1";
        standardLabels = false;
      };
      resources = {
        deployments.d.spec = {
          selector.matchLabels = sel;
          template = pod [ "redis:7.4" ];
        };
        statefulsets.s.spec = {
          serviceName = "s";
          selector.matchLabels = sel;
          template = pod [ "docker.io/library/postgres:17" ];
        };
        daemonsets.ds.spec = {
          selector.matchLabels = sel;
          template = pod [ "quay.io/cilium/agent:1.18" ];
        };
        jobs.j.spec.template = lib.recursiveUpdate (pod [ "busybox:1.37" ]) {
          spec = {
            restartPolicy = "Never";
            initContainers = [
              {
                name = "init";
                image = "alpine:3.22";
              }
            ];
          };
        };
        cronjobs.cj.spec = {
          schedule = "@daily";
          jobTemplate.spec.template = lib.recursiveUpdate (pod [ "bitnami/kubectl:1.36" ]) {
            spec.restartPolicy = "OnFailure";
          };
        };
        configmaps.cm.data.a = "1";
      };
    };
  };
  byKind = rendered: lib.listToAttrs (map (m: lib.nameValuePair m.kind m) rendered);
  templateOf =
    m:
    if m.kind == "CronJob" then m.spec.jobTemplate.spec.template else m.spec.template;
  imagesOf = m: transforms.images m;
in
{
  # Spec: common label `team: payments` on every resource and pod template; no selector changes.
  testCommonLabelEverywhere = {
    expr =
      let
        r = byKind (eval [
          workloads
          { commonLabels.team = "payments"; }
        ]).rendered;
      in
      {
        resources = lib.mapAttrs (_: m: m.metadata.labels.team or null) r;
        templates = lib.mapAttrs (_: m: (templateOf m).metadata.labels) (
          lib.filterAttrs (k: _: k != "ConfigMap") r
        );
        selectors = lib.mapAttrs (_: m: m.spec.selector.matchLabels) (
          lib.filterAttrs (k: _: builtins.elem k [ "Deployment" "StatefulSet" "DaemonSet" ]) r
        );
      };
    expected = {
      resources = {
        ConfigMap = "payments";
        CronJob = "payments";
        DaemonSet = "payments";
        Deployment = "payments";
        Job = "payments";
        StatefulSet = "payments";
      };
      templates = lib.genAttrs [ "CronJob" "DaemonSet" "Deployment" "Job" "StatefulSet" ] (_: sel // { team = "payments"; });
      selectors = lib.genAttrs [ "DaemonSet" "Deployment" "StatefulSet" ] (_: sel);
    };
  };

  testCommonLabelOverridesPackageLabel = {
    expr =
      (byKind (eval [
        {
          instances.w.package = {
            imports = [ workloads.instances.w.package ];
            resources.configmaps.cm.metadata.labels.team = "other";
          };
        }
        { commonLabels.team = "payments"; }
      ]).rendered).ConfigMap.metadata.labels.team;
    expected = "payments";
  };

  testCommonAnnotationsNotOnTemplates = {
    expr =
      let
        d = (byKind (eval [
          workloads
          { commonAnnotations."example.com/owner" = "platform"; }
        ]).rendered).Deployment;
      in
      {
        meta = d.metadata.annotations;
        template = d.spec.template.metadata ? annotations;
      };
    expected = {
      meta."example.com/owner" = "platform";
      template = false;
    };
  };

  # A common label may set a selector's label to the value the selector already has.
  testCommonLabelSameAsSelector = {
    expr =
      (byKind (eval [
        workloads
        { commonLabels.app = "w"; }
      ]).rendered).Deployment.spec.template.metadata.labels;
    expected = sel;
  };

  testSelectorConflicts = {
    expr = transforms.selectorConflicts { app = "shop"; team = "payments"; } {
      apiVersion = "apps/v1";
      kind = "Deployment";
      metadata.name = "d";
      spec = {
        selector.matchLabels = { app = "w"; team = "payments"; };
        template.metadata.labels = { app = "w"; team = "payments"; };
      };
    };
    expected = [
      {
        key = "app";
        value = "shop";
        selector = "w";
        template = "w";
        path = "spec.selector.matchLabels";
      }
    ];
  };

  testCommonLabelsOnOwnedNamespace = {
    expr =
      (eval [
        {
          namespace.create = true;
          commonLabels.team = "payments";
        }
      ]).namespaceManifest.metadata.labels.team;
    expected = "payments";
  };

  testNoTransformLeavesManifestsUnchanged = {
    expr = map imagesOf (eval [ workloads ]).rendered;
    expected = [
      [ ]
      [ "redis:7.4" ]
      [ "docker.io/library/postgres:17" ]
      [ "quay.io/cilium/agent:1.18" ]
      [
        "alpine:3.22"
        "busybox:1.37"
      ]
      [ "bitnami/kubectl:1.36" ]
    ];
  };

  # Spec: registry mirror docker.io -> registry.airgap, across all workload kinds.
  testRegistryMirror = {
    expr = lib.mapAttrs (_: imagesOf) (byKind (eval [
      workloads
      { images.registries."docker.io" = "registry.airgap"; }
    ]).rendered);
    expected = {
      ConfigMap = [ ];
      CronJob = [ "registry.airgap/bitnami/kubectl:1.36" ];
      DaemonSet = [ "quay.io/cilium/agent:1.18" ];
      Deployment = [ "registry.airgap/library/redis:7.4" ];
      Job = [
        "registry.airgap/library/alpine:3.22"
        "registry.airgap/library/busybox:1.37"
      ];
      StatefulSet = [ "registry.airgap/library/postgres:17" ];
    };
  };

  testImageReplacements = {
    expr = lib.mapAttrs (_: imagesOf) (
      lib.filterAttrs (k: _: builtins.elem k [ "Deployment" "StatefulSet" "Job" ]) (byKind (eval [
        workloads
        {
          images.registries."docker.io" = "registry.airgap";
          images.replace = {
            redis.newTag = "7.4.1";
            "docker.io/library/postgres".digest = "sha256:0123";
            busybox = {
              newName = "quay.io/prometheus/busybox";
              newTag = "latest";
            };
          };
        }
      ]).rendered)
    );
    expected = {
      Deployment = [ "registry.airgap/library/redis:7.4.1" ];
      StatefulSet = [ "registry.airgap/library/postgres@sha256:0123" ];
      Job = [
        "registry.airgap/library/alpine:3.22"
        "quay.io/prometheus/busybox:latest"
      ];
    };
  };

  testImageParsing = {
    expr = map transforms.imageName [
      "redis"
      "redis:7.4"
      "bitnami/redis:7"
      "quay.io/a/b:1@sha256:x"
      "localhost:5000/x"
      "registry.airgap:443/x/y:2"
      "docker.io/redis:7"
      "index.docker.io/redis"
      "registry-1.docker.io/library/redis"
      "index.docker.io/bitnami/redis"
      # A first component with upper case is a host, as in Docker and containerd.
      "Myreg/redis:1"
      "LocalHost/x"
    ];
    expected = [
      "docker.io/library/redis"
      "docker.io/library/redis"
      "docker.io/bitnami/redis"
      "quay.io/a/b"
      "localhost:5000/x"
      "registry.airgap:443/x/y"
      "docker.io/library/redis"
      "docker.io/library/redis"
      "docker.io/library/redis"
      "docker.io/bitnami/redis"
      "Myreg/redis"
      "LocalHost/x"
    ];
  };

  # An upper-case host is not Docker Hub, so a docker.io mirror leaves it alone.
  testUpperCaseRegistryNotMirrored = {
    expr = map (transforms.rewriteImage {
      registries."docker.io" = "registry.airgap";
      replace = { };
    }) [ "Myreg/redis:1" "redis:1" ];
    expected = [ "Myreg/redis:1" "registry.airgap/library/redis:1" ];
  };

  # Custom resources are not rewritten: their spec.template is not a pod template.
  testCustomResourceUntouched = {
    expr = transforms.apply {
      commonLabels.team = "payments";
      commonAnnotations = { };
      registries."docker.io" = "registry.airgap";
      replace = { };
    } {
      apiVersion = "example.com/v1";
      kind = "Widget";
      metadata.name = "w";
      spec.template.spec.containers = [ { image = "redis"; } ];
    };
    expected = {
      apiVersion = "example.com/v1";
      kind = "Widget";
      metadata = {
        name = "w";
        labels.team = "payments";
      };
      spec.template.spec.containers = [ { image = "redis"; } ];
    };
  };
}
