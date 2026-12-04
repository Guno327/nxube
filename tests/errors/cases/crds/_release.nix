{ lib, nxube }:
modules:
builtins.toJSON (nxube.evalRelease {
  modules = [
    { name = "demo"; namespace = "apps"; crds = [ (nxube.crd.fromJSON ../../../fixtures/crds/cert-manager-certificate.json) ]; }
  ] ++ modules;
}).config.rendered
