# Flake interface checks (task 4.3): examples/flake/flake.nix evaluated against
# this checkout, without a lock file.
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
assert names outputs.packages.${system} == [ "shop" ];
assert names outputs.checks.${system} == [ "shop" ];
assert names outputs.legacyPackages.${system}.docs == [ "redis" "web-app" ];
assert shop.manifests.Deployment.storefront.metadata.namespace == "shop";
assert names shop.manifests == [
  "Deployment"
  "HorizontalPodAutoscaler"
  "Ingress"
  "PersistentVolumeClaim"
  "Service"
  "StatefulSet"
];
pkgs.runCommand "nxube-check-example-flake" { } ''
  test -s ${outputs.packages.${system}.shop}/all.yaml
  test -s ${outputs.legacyPackages.${system}.docs.web-app}
  echo "examples/flake outputs: packages.shop, checks.shop, docs.{redis,web-app}" | tee "$out"
''
