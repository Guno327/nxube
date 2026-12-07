# All flake checks for one system.
{
  pkgs,
  lib,
  nxube,
  src,
  nixpkgsSrc,
}:
let
  harness = import ./harness.nix { inherit pkgs lib; };
  docs = import ./docs.nix { inherit pkgs lib src; };
  yaml = import ./yaml.nix { inherit pkgs lib nxube src; };
in
{
  inherit (docs) docs-site docs-capabilities;
  inherit (yaml.checks) yaml-fixtures yaml-merge-keys crd2nix-fixture crd2nix-escaping;
  offline-eval = import ./offline.nix { inherit pkgs src nixpkgsSrc; };
  inherit (import ./render.nix { inherit pkgs lib nxube; }) render-yaml11;
  inherit (import ./flake.nix { inherit pkgs lib nxube nixpkgsSrc; }) example-flake template;
  golden = (import ./golden.nix { inherit pkgs lib nxube src; }).check;
  inherit (import ./apps.nix { inherit pkgs lib nxube; }) apps-preamble apps-secrets apps-offline;

  # Task 3.8: every `nix build .#docs.<package>` output builds and has a values section.
  package-docs =
    let
      docs = lib.mapAttrs (_: nxube.packageDocs { inherit pkgs; }) (import ../examples/packages.nix);
    in
    pkgs.runCommand "nxube-check-package-docs" { } ''
      ${lib.concatStrings (
        lib.mapAttrsToList (n: d: ''
          grep -q '^# Package `' ${d} && grep -q '^### `values\.' ${d} || { echo "docs.${n} is incomplete"; exit 1; }
        '') docs
      )}
      echo "values reference builds for: ${lib.concatStringsSep ", " (builtins.attrNames docs)}" | tee "$out"
    '';

  docs-examples = import ./docs-examples.nix { inherit pkgs lib nxube src; };

  # Shell scripts under examples/ (tutorials include them) pass shellcheck.
  examples-shellcheck = pkgs.runCommand "nxube-check-examples-shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
    cd ${src}/examples
    files=$(find . -name '*.sh' | sort)
    shellcheck $files
    echo "shellcheck passed:" $files | tee "$out"
  '';

  unit = harness.mkUnitCheck {
    name = "unit";
    tests = import ./unit { inherit lib nxube; };
  };

  errors = harness.mkErrorCheck {
    name = "errors";
    inherit src nixpkgsSrc;
    cases = import ./errors;
  };
}
