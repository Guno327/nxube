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
