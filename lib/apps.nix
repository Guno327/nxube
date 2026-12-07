# Deployment apps (design D6, D17, task 5.x). Every app is a shell script
# with pinned tools in its closure and the release's render output baked in;
# none of them evaluates Nix at run time.
{ lib, pkgs }:
let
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
  core = pkgs.writeShellApplication {
    name = "nxube-app";
    inherit runtimeInputs;
    text = builtins.readFile ../apps/nxube-app.sh;
  };
  # Shown by `nix flake show` and in the generated apps reference.
  descriptions = {
    diff = "Show what a deploy would change, including pending prunes and recreates; exits 1 when there are changes";
    validate = "Server-side dry run of every phase, so admission policies and webhooks check the manifests";
    deploy = "Apply the phases in order with server-side apply, wait for readiness, prune removed resources and print the notes";
    test = "Apply the test phase, wait for its Jobs, report the result and clean up";
    destroy = "Run the destroy phases and delete the release's resources in reverse order (asks first unless --yes)";
  };
  actions = builtins.attrNames descriptions;
in
{
  # runtimeInputs: for tests that run the app with a fake kubectl first on PATH.
  inherit core actions descriptions runtimeInputs;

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
        meta.description = "${descriptions.${action}} (release ${name})";
      }
    );
}
