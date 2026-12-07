# Every example evaluates and renders (tasks 2.10 and 3.9).
{ lib, nxube }:
let
  summary =
    file:
    map (m: "${m.kind} ${m.metadata.namespace or "-"}/${m.metadata.name}") (
      (nxube.evalRelease { modules = [ file ]; }).config.rendered
    );
in
{
  testExampleTyped = {
    expr = summary ../../examples/resources/typed.nix;
    expected = [
      "ClusterRole -/hello-reader"
      "ConfigMap hello/hello-config"
      "Service hello/hello"
      "Deployment hello/hello"
      "HorizontalPodAutoscaler hello/hello"
    ];
  };

  testExampleManifests = {
    expr = summary ../../examples/resources/manifests.nix;
    expected = [
      "ServiceAccount legacy/legacy"
      "ConfigMap legacy/settings"
      "ConfigMap legacy-staging/settings"
      "Secret legacy/legacy-token"
    ];
  };

  testExampleCrds = {
    expr = summary ../../examples/resources/crds.nix;
    expected = [
      "CustomResourceDefinition -/certificates.cert-manager.io"
      "Certificate web/web-tls"
    ];
  };

  # Task 3.9: web-app with its redis dependency.
  testExampleWebAppRelease = {
    expr = summary ../../examples/web-app/release.nix;
    expected = [
      "PersistentVolumeClaim shop/storefront-redis-data"
      "Service shop/storefront"
      "Service shop/storefront-redis"
      "Deployment shop/storefront"
      "StatefulSet shop/storefront-redis"
      "HorizontalPodAutoscaler shop/storefront"
      "Ingress shop/storefront"
      "Job shop/storefront-test"
    ];
  };

  testExampleWebAppDetails =
    let
      r = (nxube.evalRelease { modules = [ ../../examples/web-app/release.nix ]; }).config.rendered;
      find = kind: name: lib.findFirst (m: m.kind == kind && m.metadata.name == name) null r;
      deploy = find "Deployment" "storefront";
      container = builtins.head deploy.spec.template.spec.containers;
    in
    {
      expr = {
        # autoscaling owns the replica count
        replicas = deploy.spec ? replicas;
        inherit (container) image env;
        redisImage = (builtins.head (find "StatefulSet" "storefront-redis").spec.template.spec.containers).image;
        storageClass = (find "PersistentVolumeClaim" "storefront-redis-data").spec.storageClassName;
        labels = (find "StatefulSet" "storefront-redis").metadata.labels."app.kubernetes.io/name";
      };
      expected = {
        replicas = false;
        image = "registry.airgap/shop/web-app:1.0.0";
        env = [
          {
            name = "LOG_LEVEL";
            value = "warn";
          }
          {
            name = "REDIS_URL";
            value = "redis://storefront-redis:6379";
          }
        ];
        redisImage = "registry.airgap/redis:7.4";
        storageClass = "csi-rawfile-default";
        labels = "redis";
      };
    };

  testExampleWebAppMinimal = {
    expr = summary {
      name = "minimal";
      instances.web = {
        package = ../../examples/web-app/package.nix;
        values = {
          image = "web-app:1.0.0";
          redis.enable = false;
        };
      };
    };
    expected = [
      "Service default/web"
      "Deployment default/web"
      "Job default/web-test"
    ];
  };

  testExampleRedisWithoutPersistence = {
    expr = summary {
      name = "cache";
      instances.cache = {
        package = ../../examples/redis/package.nix;
        values.persistence.enable = false;
      };
    };
    expected = [
      "Service default/cache"
      "StatefulSet default/cache"
    ];
  };

  # Task 6.2: tutorial examples.
  testExampleSecrets =
    let
      r = (nxube.evalRelease { modules = [ ../../examples/secrets/release.nix ]; }).config.rendered;
      secret = lib.findFirst (m: m.kind == "Secret") null r;
      isRef = v: lib.hasPrefix "nxube-secret:v1:" v;
    in
    {
      expr = {
        summary = summary ../../examples/secrets/release.nix;
        # Only references are rendered, never values.
        refs = lib.all isRef (builtins.attrValues secret.data ++ builtins.attrValues secret.stringData);
      };
      expected = {
        summary = [
          "Secret api/api"
          "Deployment api/api"
        ];
        refs = true;
      };
    };

  testExampleAirGappedImages = {
    expr = with (nxube.mkReleases { shop = ../../examples/air-gapped/release.nix; }).shop; {
      inherit images registries;
    };
    expected = {
      images = [
        "registry.airgap/library/busybox:1.37"
        "registry.airgap/library/redis:7.4.2"
        "registry.airgap/nicolaka/netshoot:v0.14"
        "registry.airgap/shop/web-app:1.0.0"
      ];
      registries = [ "registry.airgap" ];
    };
  };

  # The comments in examples/resources/release-settings.nix (docs: Writing a
  # package, release-wide settings) say what each setting does.
  testExampleReleaseSettings =
    let
      config = (nxube.evalRelease { modules = [ ../../examples/resources/release-settings.nix ]; }).config;
      sts = lib.findFirst (m: m.kind == "StatefulSet") null config.rendered;
    in
    {
      expr = {
        inherit (config.imageInventory) images;
        top = sts.metadata.annotations;
        template = sts.spec.template.metadata;
        selector = sts.spec.selector.matchLabels;
      };
      expected = {
        images = [ "registry.airgap/library/redis:7.4.1" ];
        top."example.com/owner" = "platform";
        # commonLabels reach the pod template, commonAnnotations do not.
        template.labels = {
          "app.kubernetes.io/instance" = "cache";
          "app.kubernetes.io/name" = "redis";
          team = "payments";
        };
        selector = {
          "app.kubernetes.io/instance" = "cache";
          "app.kubernetes.io/name" = "redis";
        };
      };
    };

  testExampleRedisRelease = {
    expr = summary ../../examples/redis/release.nix;
    expected = [
      "PersistentVolumeClaim data/cache-data"
      "Service data/cache"
      "StatefulSet data/cache"
    ];
  };

  testExampleWebAppExternalRedis = {
    expr = summary ../../examples/web-app/release-external-redis.nix;
    expected = [
      "Service shop/storefront"
      "Deployment shop/storefront"
      "Job shop/storefront-test"
    ];
  };

  # Extending the profile's features keeps the ones not named.
  testExampleProfileFeatures = {
    expr =
      let
        features = (nxube.evalRelease { modules = [ ../../examples/profiles/features.nix ]; }).config.profile.features;
      in
      {
        inherit (features) ingress;
        inherit (features.localStorage) storageClass;
      };
    expected = {
      ingress = {
        enabled = true;
        className = "nginx";
      };
      storageClass = "csi-rawfile-default";
    };
  };
}
