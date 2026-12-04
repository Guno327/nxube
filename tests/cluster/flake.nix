# Variants of one release `ec` for tests/cluster/exit-codes.sh (task 5.16).
# Run against a real cluster; not part of `nix flake check`.
{
  inputs = {
    nxube.url = "path:../..";
    nixpkgs.follows = "nxube/nixpkgs";
  };

  outputs =
    { nixpkgs, nxube, ... }:
    let
      inherit (nixpkgs) lib;
      base = {
        name = "ec";
        namespace = {
          name = "nxube-exit-codes";
          create = true;
        };
        deploy.timeout = "60s";
        resources.configmaps.a.data.x = "1";
      };
      v1 = [
        base
        { resources.configmaps.b.data.y = "1"; }
      ];
      job = command: {
        resources.jobs.pre = lib.mkMerge [
          (nxube.lib.phase "pre-deploy" { })
          {
            spec.backoffLimit = 0;
            spec.template.spec = {
              restartPolicy = "Never";
              containers = [
                {
                  name = "c";
                  image = "busybox:1.37";
                  inherit command;
                }
              ];
            };
          }
        ];
      };
    in
    nxube.lib.mkFlake {
      inherit nixpkgs;
      systems = [ "x86_64-linux" ];
      releases = {
        inherit v1;
        # a changed, b removed: diff lists a change and a prune.
        v2 = [
          base
          { resources.configmaps.a.data.x = lib.mkForce "2"; }
        ];
        # Rejected by the API server: exit 4.
        invalid = v1 ++ [
          {
            resources.services.bad.spec = {
              selector.app = "x";
              ports = [ { port = 99999; } ];
            };
          }
        ];
        # A failing pre-deploy Job: exit 5.
        failing-job = v1 ++ [
          (job [ "false" ])
        ];
        # Holds the lock for a while: a concurrent run exits 6.
        slow = v1 ++ [
          (job [
            "sleep"
            "40"
          ])
        ];
        # Targets a context that is not the current one: exit 7.
        other-context = v1 ++ [
          { profile.context = "no-such-context"; }
        ];
      };
    };
}
