# Spec: `nix flake check` fails on an invalid release. Evaluating the check
# derivation of mkFlake (as flake check does) must fail with the release and
# option path. pkgs is a stub: evaluation fails before anything is built.
{ lib, nxube }:
let
  stubPkgs = {
    runCommand =
      name: env: script:
      derivation (
        {
          inherit name;
          system = "x86_64-linux";
          builder = "/bin/sh";
          args = [ "-c" script ];
        }
        // builtins.removeAttrs env [ "passthru" "nativeBuildInputs" ]
      );
    yq-go = null;
    jq = null;
  };
  flake = nxube.mkFlake {
    nixpkgs.legacyPackages.x86_64-linux = stubPkgs;
    systems = [ "x86_64-linux" ];
    releases.good.resources.configmaps.ok = { };
    releases.bad = {
      _file = "releases/bad.nix";
      resources.deployments.web.spec.replicas = "three";
    };
  };
in
builtins.seq flake.checks.x86_64-linux.good.drvPath flake.checks.x86_64-linux.bad.drvPath
