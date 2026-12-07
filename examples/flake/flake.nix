{
  description = "Example nxube project: the web-app and redis releases";

  inputs = {
    # In your own project: github:Guno327/nxube
    nxube.url = "path:../..";
    nixpkgs.follows = "nxube/nixpkgs";
  };

  # --8<-- [start:outputs]
  outputs =
    { nixpkgs, nxube, ... }:
    nxube.lib.mkFlake {
      inherit nixpkgs;
      releases = {
        shop = ../web-app/release.nix;
        cache = ../redis/release.nix;
      };
      # --8<-- [start:packages]
      # nix build .#docs.<name>: the values reference of each package
      packages = {
        web-app = ../web-app/package.nix;
        redis = ../redis/package.nix;
      };
      # --8<-- [end:packages]
    };
  # --8<-- [end:outputs]
}
