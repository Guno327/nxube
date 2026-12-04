# Vendored CRDs (crd2nix output) behave exactly like the JSON source (task 2.7).
{ lib, nxube }:
let
  fromNix = nxube.crd.fromNix (import ../fixtures/crds/cert-manager-certificate.nix);
  fromJSON = nxube.crd.fromJSON ../fixtures/crds/cert-manager-certificate.json;
in
{
  testCrd2nixSameDescriptorAsJSON = {
    expr = builtins.toJSON fromNix == builtins.toJSON [ fromJSON ];
    expected = true;
  };

  testCrd2nixUsableInRelease = {
    expr =
      (builtins.head
        (nxube.evalRelease {
          modules = [
            {
              name = "demo";
              crds = [ fromNix ];
              resources."certificates.cert-manager.io".x.spec = {
                secretName = "x";
                issuerRef.name = "ca";
              };
            }
          ];
        }).config.rendered
      ).kind;
    expected = "Certificate";
  };
}
