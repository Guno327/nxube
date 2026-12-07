# A registered CRD whose content is not checked (docs: Tutorials > Custom resources).
{ nxube, ... }:
{
  crds = [ (nxube.crd.untyped (nxube.crd.fromNix (import ./cert-manager-certificate.nix))) ];
  resources."certificates.cert-manager.io".web-tls.spec.anything = "goes";
}
