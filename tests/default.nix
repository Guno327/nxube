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
  inherit (yaml.checks) yaml-fixtures crd2nix-fixture crd2nix-escaping;
  offline-eval = import ./offline.nix { inherit pkgs src nixpkgsSrc; };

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
