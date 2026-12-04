{ lib, nxube }:
let c = nxube.crd.fromJSON ../../../fixtures/crds/cert-manager-certificate.json; in
builtins.toJSON (nxube.evalRelease { modules = [ {
  name = "demo";
  crds = [ c (nxube.crd.untyped c) ];
  resources."certificates.cert-manager.io".x = { };
} ]; }).config.rendered
