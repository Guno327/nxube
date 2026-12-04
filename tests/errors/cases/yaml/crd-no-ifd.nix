# Spec: a YAML CRD with IFD disallowed names the file and the alternative.
{ lib, nxube, pkgs }:
builtins.toJSON (nxube.evalRelease {
  modules = [
    {
      name = "demo";
      crds = nxube.crd.fromYAML { inherit pkgs; } ../../../fixtures/crds/cert-manager-certificate.yaml;
    }
  ];
}).config.rendered
