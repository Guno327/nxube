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
  inherit (yaml.checks) yaml-fixtures yaml-merge-keys crd2nix-fixture crd2nix-keeps-output crd2nix-escaping;
  offline-eval = import ./offline.nix { inherit pkgs src nixpkgsSrc; };
  inherit (import ./render.nix { inherit pkgs lib nxube; }) render-yaml11;
  inherit (import ./flake.nix { inherit pkgs lib nxube nixpkgsSrc; }) example-flake template;
  golden = (import ./golden.nix { inherit pkgs lib nxube src; }).check;
  inherit (import ./apps.nix { inherit pkgs lib nxube; }) apps-preamble apps-secrets apps-offline apps-failures;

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

  # The docs-examples scanner, on a fixture tree: code written into a ```nix
  # block, an include mixed with code, an empty block and a missing section
  # are found; generated reference pages are not scanned.
  docs-examples-scanner =
    let
      scan = (import ./docs-examples.nix { inherit pkgs lib nxube; src = ./fixtures/docs-examples; }).passthru;
    in
    assert scan.inlineBlocks == [
      "docs/page.md:17"
      "docs/page.md:25"
      "docs/page.md:32"
    ];
    assert map (i: "${i.file}:${i.section}") scan.missingSections == [ "examples/sections.nix:gone" ];
    pkgs.runCommand "nxube-check-docs-examples-scanner" { } ''
      echo "docs-examples finds inline nix blocks and missing sections" | tee "$out"
    '';

  # `nix run .#bench` rejects run counts and budgets it cannot measure against
  # (exit 2) instead of printing OK without a single run.
  bench-args =
    let
      bench = import ./bench { inherit pkgs lib src nixpkgsSrc; };
    in
    pkgs.runCommand "nxube-check-bench-args" { } ''
      for args in "0" "abc" "-1" "1.5" "3 abc" "3 -1"; do
        code=0
        ${lib.getExe bench} $args >/dev/null 2>&1 || code=$?
        if [ "$code" != 2 ]; then
          echo "nix run .#bench -- $args: exit $code, want 2"; exit 1
        fi
      done
      echo "bench rejects invalid run counts and budgets" | tee "$out"
    '';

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
