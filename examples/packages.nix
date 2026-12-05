# Packages whose values reference is built as `nix build .#docs.<name>`.
{
  web-app = ./web-app/package.nix;
  redis = ./redis/package.nix;
  api = ./secrets/package.nix;
}
