{
  description = "Kubernetes releases with nxube";

  inputs = {
    # Where nxube is hosted. Replace OWNER, or override it:
    #   nix flake check --override-input nxube <nxube flake>
    nxube.url = "github:OWNER/nxube";
    nixpkgs.follows = "nxube/nixpkgs";
  };

  outputs =
    { nixpkgs, nxube, ... }:
    nxube.lib.mkFlake {
      inherit nixpkgs;

      # nix build .#hello      -> result/*.yaml
      # nix flake check        -> evaluates and renders every release
      releases.hello = ./releases/hello.nix;

      # nix build .#docs.hello -> values reference
      packages.hello = ./packages/hello.nix;
    };
}
