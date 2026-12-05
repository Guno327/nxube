# Custom resources from a vendored CRD (docs: Tutorials > Custom resources).
# cert-manager-certificate.nix was produced by:
#   nix run github:Guno327/nxube#crd2nix -- cert-manager.crds.yaml cert-manager-certificate.nix
{ nxube, ... }:
let
  certManagerCRDs = import ./cert-manager-certificate.nix;
in
{
  name = "web-tls";
  namespace = "web";

  # Make the kind available: resources."certificates.cert-manager.io".<name>
  crds = [ (nxube.crd.fromNix certManagerCRDs) ];

  # Optionally install the CRD itself, as a raw manifest.
  manifests = certManagerCRDs;

  resources."certificates.cert-manager.io".web-tls.spec = {
    secretName = "web-tls";
    dnsNames = [ "web.airgap" ];
    duration = "2160h";
    issuerRef = {
      name = "internal-ca";
      kind = "ClusterIssuer";
    };
  };
}
