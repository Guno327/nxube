# Golden tests (task 4.4): example renders must match the committed output in
# tests/golden/<example>/ byte for byte. After an intended change, run
# `nix run .#update-golden` from the repository root and review the diff.
{
  pkgs,
  lib,
  nxube,
  src,
}:
let
  examples = {
    shop = ../examples/web-app/release.nix;
    typed = ../examples/resources/typed.nix;
    manifests = ../examples/resources/manifests.nix;
    crds = ../examples/resources/crds.nix;
    api = ../examples/secrets/release.nix;
    air-gapped = ../examples/air-gapped/release.nix;
  };
  renders = lib.mapAttrs (
    name: module:
    nxube.renderRelease { inherit pkgs; } {
      inherit name;
      config = (nxube.evalRelease { modules = [ module ]; }).config;
    }
  ) examples;
in
{
  inherit renders;

  check = pkgs.runCommand "nxube-check-golden" { } ''
    status=0
    ${lib.concatStrings (
      lib.mapAttrsToList (name: r: ''
        if ! diff -r ${src}/tests/golden/${name} ${r} > diff.txt; then
          echo "golden output of ${name} differs (run nix run .#update-golden):"
          head -40 diff.txt
          status=1
        fi
      '') renders
    )}
    [ $status = 0 ] || exit 1
    echo "golden renders match: ${lib.concatStringsSep ", " (builtins.attrNames renders)}" | tee "$out"
  '';

  update = pkgs.writeShellApplication {
    name = "update-golden";
    text = ''
      if [ ! -f flake.nix ] || [ ! -d tests/golden ]; then
        echo "run from the nxube repository root" >&2
        exit 1
      fi
      ${lib.concatStrings (
        lib.mapAttrsToList (name: r: ''
          rm -rf tests/golden/${name}
          cp -r --no-preserve=mode ${r} tests/golden/${name}
          echo "updated tests/golden/${name}"
        '') renders
      )}
    '';
  };
}
