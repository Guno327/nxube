# Deployment apps (design D6, D17, task 5.x). Every app is a shell script
# with pinned tools in its closure and the release's render output baked in;
# none of them evaluates Nix at run time.
{ lib, pkgs }:
let
  core = pkgs.writeShellApplication {
    name = "nxube-app";
    runtimeInputs = [
      pkgs.kubectl
      pkgs.jq
      pkgs.yq-go
      pkgs.coreutils
      pkgs.util-linux
      pkgs.gnugrep
      pkgs.gnused
      pkgs.findutils
      pkgs.gawk
      # kubectl diff runs KUBECTL_EXTERNAL_DIFF="diff -u -N".
      pkgs.diffutils
    ];
    text = builtins.readFile ../apps/nxube-app.sh;
  };
  actions = [
    "diff"
    "validate"
    "deploy"
    "test"
    "destroy"
  ];
in
{
  inherit core actions;

  # { diff, validate, deploy, test, destroy } for one rendered release.
  # `name` is the flake attribute (and release) name.
  forRelease =
    { name, render }:
    lib.genAttrs actions (
      action:
      pkgs.writeShellApplication {
        name = "${name}-${action}";
        text = ''
          export NXUBE_RELEASE_DIR=${render}
          export NXUBE_APP_NAME="nix run .#${name}.${action} --"
          exec ${lib.getExe core} ${action} "$@"
        '';
        meta.description = "${action} release ${name}";
      }
    );
}
