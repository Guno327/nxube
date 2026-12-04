# Spec (packages): "Offline evaluation". Renders a release with packages,
# dependencies, CRDs and profile checks inside the build sandbox, which has no
# network and no cluster access.
{
  pkgs,
  src,
  nixpkgsSrc,
}:
pkgs.runCommand "nxube-check-offline-eval" { nativeBuildInputs = [ pkgs.nix pkgs.jq ]; } ''
  export NIX_STATE_DIR=$PWD/nix NIX_STORE_DIR=$PWD/store NIX_LOG_DIR=$PWD/log HOME=$PWD
  nix-store --init
  nix-instantiate --eval --strict --json --readonly-mode -E '
    let
      lib = import ${nixpkgsSrc}/lib;
      nxube = import ${src}/lib { inherit lib; };
    in
    (nxube.evalRelease {
      modules = [
        ${src}/examples/resources/crds.nix
        {
          instances.app.package = ${src}/tests/fixtures/packages/app.nix;
          instances.mon.package = ${src}/tests/fixtures/packages/monitored.nix;
        }
      ];
    }).config.rendered
  ' > rendered.json
  echo "rendered $(jq length rendered.json) resources without network access" | tee "$out"
''
