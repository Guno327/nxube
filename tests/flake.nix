# Flake interface checks (tasks 4.3, 4.9): examples/flake/flake.nix and the
# flake template evaluated against this checkout, without a lock file.
{
  pkgs,
  lib,
  nxube,
  nixpkgsSrc,
}:
let
  inherit (pkgs.stdenv.hostPlatform) system;
  outputs = (import ../examples/flake/flake.nix).outputs {
    nixpkgs = nixpkgsSrc;
    nxube.lib = nxube;
  };
  names = attrs: builtins.attrNames attrs;
  shop = outputs.legacyPackages.${system}.nxube.releases.shop;
in
assert names outputs == [ "apps" "checks" "legacyPackages" "packages" ];
assert names outputs.packages == [ "aarch64-darwin" "aarch64-linux" "x86_64-linux" ];
assert names outputs.packages.${system} == [
  "cache"
  "shop"
];
assert names outputs.checks.${system} == [
  "cache"
  "shop"
];
assert names outputs.legacyPackages.${system}.docs == [ "redis" "web-app" ];
assert shop.manifests.Deployment.storefront.metadata.namespace == "shop";
assert names shop.manifests == [
  "Deployment"
  "HorizontalPodAutoscaler"
  "Ingress"
  "Job"
  "PersistentVolumeClaim"
  "Service"
  "StatefulSet"
];
{
  example-flake = pkgs.runCommand "nxube-check-example-flake" { } ''
    test -s ${outputs.packages.${system}.shop}/all.yaml
    test -s ${outputs.packages.${system}.cache}/all.yaml
    test -s ${outputs.legacyPackages.${system}.docs.web-app}
    echo "examples/flake outputs: packages.{cache,shop}, checks.{cache,shop}, docs.{redis,web-app}" | tee "$out"
  '';

  # Task 4.9: the flake template, instantiated against this checkout.
  template =
    let
      t = (import ../template/flake.nix).outputs {
        nixpkgs = nixpkgsSrc;
        nxube.lib = nxube;
      };
    in
    assert names t.packages.${system} == [ "hello" ];
    assert names t.checks.${system} == [ "hello" ];
    pkgs.runCommand "nxube-check-template" { } ''
      grep -q '^kind: Deployment' ${t.packages.${system}.hello}/main.yaml
      grep -q 'Hello from nxube!' ${t.packages.${system}.hello}/main.yaml
      grep -q '^### `values.message`' ${t.legacyPackages.${system}.docs.hello}
      echo "template renders release hello" | tee "$out"
    '';
}
