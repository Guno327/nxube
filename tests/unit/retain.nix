# Resource retention (task 5.13).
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
    }).config.rendered;
  crd = {
    apiVersion = "apiextensions.k8s.io/v1";
    kind = "CustomResourceDefinition";
    metadata.name = "widgets.example.com";
    spec = {
      group = "example.com";
      scope = "Namespaced";
      names = {
        kind = "Widget";
        plural = "widgets";
      };
      versions = [
        {
          name = "v1";
          served = true;
          storage = true;
          schema.openAPIV3Schema.type = "object";
        }
      ];
    };
  };
  annotationOf = kind: r: (lib.findFirst (m: m.kind == kind) null r).metadata.annotations or { };
in
{
  testRetainHelper = {
    expr = annotationOf "PersistentVolumeClaim" (eval [
      { resources.persistentvolumeclaims.data = lib.mkMerge [ nxube.retain { spec.resources.requests.storage = "1Gi"; } ]; }
    ]);
    expected."nxube.dev/retain" = "true";
  };

  testRetainCRDsByDefault = {
    expr = annotationOf "CustomResourceDefinition" (eval [ { manifests = [ crd ]; } ]);
    expected."nxube.dev/retain" = "true";
  };

  testRetainCRDsOff = {
    expr = annotationOf "CustomResourceDefinition" (eval [
      {
        retainCRDs = false;
        manifests = [ crd ];
      }
    ]);
    expected = { };
  };

  testRetainCRDOptOut = {
    expr = annotationOf "CustomResourceDefinition" (eval [
      { manifests = [ (lib.recursiveUpdate crd { metadata.annotations."nxube.dev/retain" = "false"; }) ]; }
    ]);
    expected."nxube.dev/retain" = "false";
  };

  testRetainNotOnOtherKinds = {
    expr = annotationOf "ConfigMap" (eval [ { resources.configmaps.c = { }; } ]);
    expected = { };
  };
}
