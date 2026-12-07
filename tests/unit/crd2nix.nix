# Vendored CRDs (crd2nix output) behave exactly like the JSON source (task 2.7).
{ lib, nxube }:
let
  fromNix = nxube.crd.fromNix (import ../fixtures/crds/cert-manager-certificate.nix);
  fromJSON = nxube.crd.fromJSON ../fixtures/crds/cert-manager-certificate.json;

  # The `# Use:` line crd2nix writes at the top of its output, as a release
  # module, with ./this-file.nix pointing at the fixture.
  fixture = ../fixtures/crds/cert-manager-certificate.nix;
  useLine = lib.findFirst (lib.hasPrefix "# Use: ") (throw "no `# Use:' line") (
    lib.splitString "\n" (builtins.readFile fixture)
  );
  useModule = import (
    builtins.toFile "crd2nix-use.nix" "{ nxube, ... }: { ${
      lib.replaceStrings [ "# Use: " "./this-file.nix" ] [ "" "${fixture}" ] useLine
    } }"
  );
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

  testCrd2nixUseLineWorksInRelease = {
    expr =
      (builtins.head
        (nxube.evalRelease {
          modules = [
            useModule
            {
              name = "demo";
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
