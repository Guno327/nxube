# Raw manifest input and resource identity (task 2.8).
{ lib, nxube }:
let
  render =
    modules:
    (nxube.evalRelease {
      modules = [
        {
          name = "demo";
          namespace = "apps";
          standardLabels = false; # labels are tested in labels.nix
        }
      ] ++ modules;
    }).config.rendered;
  cm = name: data: {
    apiVersion = "v1";
    kind = "ConfigMap";
    metadata.name = name;
    inherit data;
  };
in
{
  testManifestValidatedAndNamespaced = {
    expr = render [ { manifests = [ (cm "settings" { a = "1"; }) ]; } ];
    expected = [
      {
        apiVersion = "v1";
        kind = "ConfigMap";
        metadata = {
          name = "settings";
          namespace = "apps";
        };
        data.a = "1";
      }
    ];
  };

  testManifestSameNameOtherNamespaces = {
    expr = map (m: m.metadata.namespace) (render [
      {
        manifests = [
          (lib.recursiveUpdate (cm "settings" { }) { metadata.namespace = "a"; })
          (lib.recursiveUpdate (cm "settings" { }) { metadata.namespace = "b"; })
        ];
      }
    ]);
    expected = [
      "a"
      "b"
    ];
  };

  testManifestListAndNestedLists = {
    expr = map (m: m.metadata.name) (render [
      {
        manifests = [
          {
            apiVersion = "v1";
            kind = "List";
            items = [
              (cm "one" { })
              (cm "two" { })
            ];
          }
          [
            [ (cm "three" { }) ]
            null
          ]
        ];
      }
    ]);
    expected = [
      "one"
      "three"
      "two"
    ];
  };

  # kubectl flattens a `List` inside a `List`; nulls among the items are ignored.
  testManifestNestedListObjects = {
    expr = map (m: m.metadata.name) (render [
      {
        manifests = [
          {
            apiVersion = "v1";
            kind = "List";
            items = [
              (cm "c" { })
              null
              {
                apiVersion = "v1";
                kind = "List";
                items = [ (cm "d" { }) ];
              }
            ];
          }
        ];
      }
    ]);
    expected = [
      "c"
      "d"
    ];
  };

  testManifestCustomResource = {
    expr = (builtins.head (render [
      {
        crds = [ (nxube.crd.fromJSON ../fixtures/crds/cert-manager-certificate.json) ];
        manifests = [
          {
            apiVersion = "cert-manager.io/v1";
            kind = "Certificate";
            metadata.name = "web-tls";
            spec = {
              secretName = "web-tls";
              issuerRef.name = "ca";
            };
          }
        ];
      }
    ])).metadata;
    expected = {
      name = "web-tls";
      namespace = "apps";
    };
  };

  testManifestMixedWithTypedResources = {
    expr = map (m: m.kind) (render [
      {
        manifests = [ (cm "settings" { }) ];
        resources.services.web.spec.ports = [ { port = 80; } ];
      }
    ]);
    expected = [
      "ConfigMap"
      "Service"
    ];
  };

  # Equal definitions under two keys collapse into one resource.
  testIdentityEqualDuplicatesCollapse = {
    expr = builtins.length (render [
      {
        resources.configmaps.a = {
          metadata.name = "settings";
          data.x = "1";
        };
        resources.configmaps.settings.data.x = "1";
      }
    ]);
    expected = 1;
  };

  # Identical raw manifests (for example one file included twice) collapse;
  # list fields are not concatenated.
  testIdentityEqualManifestsCollapse = {
    expr = render [
      {
        manifests = [
          (cm "settings" { x = "1"; })
          (cm "settings" { x = "1"; })
          (lib.recursiveUpdate (cm "settings" { x = "1"; }) { metadata.namespace = "apps"; })
          {
            apiVersion = "v1";
            kind = "Service";
            metadata.name = "web";
            spec.ports = [ { port = 80; } ];
          }
        ];
        resources.services.web.spec.ports = [ { port = 80; } ];
      }
    ];
    expected = [
      {
        apiVersion = "v1";
        kind = "ConfigMap";
        metadata = {
          name = "settings";
          namespace = "apps";
        };
        data.x = "1";
      }
      {
        apiVersion = "v1";
        kind = "Service";
        metadata = {
          name = "web";
          namespace = "apps";
        };
        spec.ports = [ { port = 80; } ];
      }
    ];
  };

  # Raw copies that differ only in null fields (kubectl's
  # `creationTimestamp: null`) render the same and collapse.
  testIdentityManifestsDifferingInNullsCollapse = {
    expr = render [
      {
        manifests = [
          (cm "settings" { x = "1"; })
          (lib.recursiveUpdate (cm "settings" { x = "1"; }) {
            metadata.creationTimestamp = null;
            immutable = null;
          })
        ];
      }
    ];
    expected = [
      {
        apiVersion = "v1";
        kind = "ConfigMap";
        metadata = {
          name = "settings";
          namespace = "apps";
        };
        data.x = "1";
      }
    ];
  };

  # A namespaced raw manifest with metadata.namespace = null gets the release
  # namespace, like one that leaves it out.
  testManifestNullNamespaceGetsReleaseNamespace = {
    expr = map (m: m.metadata) (render [
      { manifests = [ (lib.recursiveUpdate (cm "settings" { }) { metadata.namespace = null; }) ]; }
    ]);
    expected = [
      {
        name = "settings";
        namespace = "apps";
      }
    ];
  };

  # The same for cluster-scoped kinds: a typed resource and an identical raw
  # manifest give one resource.
  testIdentityEqualClusterScopedCollapse = {
    expr = render [
      {
        resources.clusterroles.reader.rules = [ { verbs = [ "get" ]; } ];
        manifests = [
          {
            apiVersion = "rbac.authorization.k8s.io/v1";
            kind = "ClusterRole";
            metadata.name = "reader";
            rules = [ { verbs = [ "get" ]; } ];
          }
        ];
      }
    ];
    expected = [
      {
        apiVersion = "rbac.authorization.k8s.io/v1";
        kind = "ClusterRole";
        metadata.name = "reader";
        rules = [ { verbs = [ "get" ]; } ];
      }
    ];
  };

  # Equal definitions of the same key from two modules merge (design D4).
  testIdentitySameKeyEqualContentMerges = {
    expr = render [
      {
        _file = "a.nix";
        resources.configmaps.settings.data.x = "1";
      }
      {
        _file = "b.nix";
        resources.configmaps.settings.data.x = "1";
      }
    ];
    expected = [
      {
        apiVersion = "v1";
        kind = "ConfigMap";
        metadata = {
          name = "settings";
          namespace = "apps";
        };
        data.x = "1";
      }
    ];
  };

  # Same name, different kinds or namespaces: not duplicates.
  testIdentityDifferentKindsCoexist = {
    expr = builtins.length (render [
      {
        resources.configmaps.web = { };
        resources.secrets.web = { };
        resources.configmaps.other = {
          metadata = {
            name = "web";
            namespace = "elsewhere";
          };
        };
      }
    ]);
    expected = 3;
  };
}
