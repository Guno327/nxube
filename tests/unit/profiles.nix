# Cluster profiles and API availability (task 3.5).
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
  kinds = modules: map (m: m.kind) (eval modules).rendered;
  monitored = {
    instances.mon.package = ../fixtures/packages/monitored.nix;
  };
  hasApiIn =
    modules: gv:
    (eval (modules ++ [ { instances.probe.package = { release, ... }: { package = { name = "probe"; version = "0"; }; resources.configmaps.probe.data.v = lib.boolToString (release.hasApi gv); }; } ])).rendered;
  probe = modules: gv: (builtins.head (hasApiIn modules gv)).data.v;
in
{
  testProfileCanonicalDefaults = {
    expr = {
      inherit (nxube.profiles.canonical-k8s) name kubernetesVersion context;
      storage = nxube.profiles.canonical-k8s.features.localStorage.storageClass;
      gateway = nxube.profiles.canonical-k8s.features.gateway.className;
    };
    expected = {
      name = "canonical-k8s";
      kubernetesVersion = "1.36.6";
      context = "k8s";
      storage = "csi-rawfile-default";
      gateway = "ck-gateway";
    };
  };

  testProfileHasApiBuiltin = {
    expr = map (probe [ ]) [
      "apps/v1"
      "gateway.networking.k8s.io/v1"
      "monitoring.coreos.com/v1"
    ];
    expected = [
      "true"
      "true"
      "false"
    ];
  };

  # Spec: ServiceMonitor only if the profile lists monitoring.coreos.com/v1.
  testProfileConditionalServiceMonitorAbsent = {
    expr = kinds [ monitored ];
    expected = [ "PersistentVolumeClaim" ];
  };

  testProfileConditionalServiceMonitorPresent = {
    expr = kinds [
      monitored
      { profile.extraApiResources = [ "monitoring.coreos.com/v1" ]; }
    ];
    expected = [
      "PersistentVolumeClaim"
      "ServiceMonitor"
    ];
  };

  testProfileFeaturesReachPackages = {
    expr = (builtins.head (eval [ monitored ]).rendered).spec.storageClassName;
    expected = "csi-rawfile-default";
  };

  # Setting one feature keeps the profile's other features.
  testProfileFeaturesMergePerKey = {
    expr =
      let
        f = (eval [ { profile.features.ingress = { enabled = true; className = "nginx"; }; } ]).profile.features;
      in
      {
        inherit (f) ingress localStorage;
        gateway = f.gateway.className;
      };
    expected = {
      ingress = {
        enabled = true;
        className = "nginx";
      };
      localStorage = {
        enabled = true;
        storageClass = "csi-rawfile-default";
      };
      gateway = "ck-gateway";
    };
  };

  testProfileFeaturesKeepStorageClass = {
    expr =
      (builtins.head (eval [
        monitored
        { profile.features.ingress.enabled = true; }
      ]).rendered).spec.storageClassName;
    expected = "csi-rawfile-default";
  };

  testProfileFeaturesOverrideLeaf = {
    expr =
      (eval [ { profile.features.localStorage.storageClass = "fast"; } ]).profile.features.localStorage;
    expected = {
      enabled = true;
      storageClass = "fast";
    };
  };

  testProfileFeaturesForceReplacesAll = {
    expr = builtins.attrNames (eval [ { profile.features = lib.mkForce { network.enabled = true; }; } ]).profile.features;
    expected = [ "network" ];
  };

  testProfileHasKindEntries = {
    expr =
      let
        r = eval [
          { profile.extraApiResources = [ "example.com/v1/Widget" ]; }
          {
            instances.probe.package =
              { release, ... }:
              {
                package = {
                  name = "probe";
                  version = "0";
                };
                resources.configmaps.probe.data = {
                  widget = lib.boolToString (release.hasKind "example.com/v1" "Widget");
                  gadget = lib.boolToString (release.hasKind "example.com/v1" "Gadget");
                  api = lib.boolToString (release.hasApi "example.com/v1");
                };
              };
          }
        ];
      in
      (builtins.head r.rendered).data;
    expected = {
      widget = "true";
      gadget = "false";
      api = "true";
    };
  };

  testProfileReplacedWhole = {
    expr = probe [
      {
        profile = nxube.profiles.canonical-k8s // {
          name = "minimal";
          apiResources = [ "v1" ];
        };
      }
    ] "apps/v1";
    expected = "false";
  };

  # Task 3.10: ranges are inclusive and compared by major.minor.
  testVersionRangeInclusive = {
    expr = map (
      kubernetesVersions:
      builtins.length (eval [
        {
          instances.x.package = {
            package = {
              name = "x";
              version = "1";
              inherit kubernetesVersions;
            };
            resources.configmaps.x = { };
          };
        }
      ]).rendered
    ) [
      { min = "1.36"; }
      { max = "1.36"; }
      {
        min = "1.9";
        max = "1.36";
      }
      { }
    ];
    expected = [
      1
      1
      1
      1
    ];
  };

  testVersionRangeFollowsProfile = {
    expr = builtins.length (eval [
      { profile.kubernetesVersion = "1.35.11"; }
      {
        instances.x.package = {
          package = {
            name = "x";
            version = "1";
            kubernetesVersions.max = "1.35";
          };
          resources.configmaps.x = { };
        };
      }
    ]).rendered;
    expected = 1;
  };
}
