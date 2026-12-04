{
  description = "Example nxube project: the web-app release";

  inputs = {
    # In your own project: github:<org>/nxube
    nxube.url = "path:../..";
    nixpkgs.follows = "nxube/nixpkgs";
  };

  outputs =
    { nixpkgs, nxube, ... }:
    nxube.lib.mkFlake {
      inherit nixpkgs;
      releases.shop = ../web-app/release.nix;
      packages = {
        web-app = ../web-app/package.nix;
        redis = ../redis/package.nix;
      };
    };
}
