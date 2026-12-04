# CRD-defined kinds (task 2.6), using the cert-manager Certificate CRD.
{ lib, nxube }:
let
  certCRD = nxube.crd.fromJSON ../fixtures/crds/cert-manager-certificate.json;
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
  certificate = {
    secretName = "web-tls";
    dnsNames = [ "web.airgap" ];
    duration = "2160h";
    issuerRef = {
      name = "internal-ca";
      kind = "ClusterIssuer";
    };
  };
in
{
  testCrdDescriptor = {
    expr = {
      inherit (certCRD)
        name
        group
        kind
        plural
        namespaced
        preferredApiVersion
        ;
    };
    expected = {
      name = "certificates.cert-manager.io";
      group = "cert-manager.io";
      kind = "Certificate";
      plural = "certificates";
      namespaced = true;
      preferredApiVersion = "cert-manager.io/v1";
    };
  };

  testCrdValidCustomResource = {
    expr = render [
      {
        crds = [ certCRD ];
        resources."certificates.cert-manager.io".web-tls.spec = certificate;
      }
    ];
    expected = [
      {
        apiVersion = "cert-manager.io/v1";
        kind = "Certificate";
        metadata = {
          name = "web-tls";
          namespace = "apps";
        };
        spec = certificate;
      }
    ];
  };

  testCrdMetadataIsTypedObjectMeta = {
    expr = (builtins.head (render [
      {
        crds = [ certCRD ];
        resources."certificates.cert-manager.io".web-tls = {
          metadata.labels.app = "web";
          spec = certificate;
        };
      }
    ])).metadata.labels;
    expected.app = "web";
  };

  testCrdUntypedAcceptsAnything = {
    expr = (builtins.head (render [
      {
        crds = [ (nxube.crd.untyped certCRD) ];
        resources."certificates.cert-manager.io".x.spec.notInSchema = [ 1 ];
      }
    ])).spec;
    expected.notInSchema = [ 1 ];
  };

  testCrdDeclareWithoutDocument = {
    expr = builtins.head (render [
      {
        crds = [
          (nxube.crd.declare {
            group = "example.com";
            kind = "Widget";
            plural = "widgets";
            versions = [
              "v1alpha1"
              "v1"
            ];
            namespaced = false;
          })
        ];
        resources."widgets.example.com".w.spec.size = 3;
      }
    ]);
    expected = {
      apiVersion = "example.com/v1";
      kind = "Widget";
      metadata.name = "w";
      spec.size = 3;
    };
  };

  testCrdRegisteredTwiceIdentical = {
    expr = builtins.length (render [
      {
        crds = [
          certCRD
          [ certCRD ]
        ];
        resources."certificates.cert-manager.io".a.spec = certificate;
      }
    ]);
    expected = 1;
  };

  testCrdFromNixClusterScoped = {
    expr =
      let
        d = nxube.crd.fromNix {
          kind = "CustomResourceDefinition";
          spec = {
            group = "example.com";
            names = {
              kind = "Gadget";
              plural = "gadgets";
            };
            scope = "Cluster";
            versions = [
              {
                name = "v1beta1";
                served = true;
                storage = false;
              }
              {
                name = "v1";
                served = true;
                storage = true;
              }
              {
                name = "v2";
                served = false;
                storage = false;
              }
            ];
          };
        };
      in
      {
        inherit (d) name namespaced preferredApiVersion;
        served = builtins.attrNames d.apiVersions;
      };
    expected = {
      name = "gadgets.example.com";
      namespaced = false;
      preferredApiVersion = "example.com/v1";
      served = [
        "example.com/v1"
        "example.com/v1beta1"
      ];
    };
  };
}
