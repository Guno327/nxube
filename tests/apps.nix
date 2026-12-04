# Deployment app tests that need no cluster (tasks 5.1-5.17). They run the
# real app scripts in the build sandbox against fake kubeconfigs; behaviour
# against a cluster is verified on the kube VM.
{
  pkgs,
  lib,
  nxube,
}:
let
  render = nxube.renderRelease { inherit pkgs; } {
    name = "web";
    config =
      (nxube.evalRelease {
        modules = [
          {
            name = "web";
            namespace = "apps";
            profile.context = "prod";
            resources.configmaps.settings.data.a = "1";
          }
        ];
      }).config;
  };
  deploy = lib.getExe render.deploy;

  # Two contexts; the server is unreachable, so the connection check fails
  # with exit 3 once the guards pass.
  kubeconfig = pkgs.writeText "kubeconfig" (
    builtins.toJSON {
      apiVersion = "v1";
      kind = "Config";
      current-context = "dev";
      clusters = [
        {
          name = "c";
          cluster.server = "https://10.77.0.10:1";
        }
      ];
      users = [
        {
          name = "u";
          user.token = "t";
        }
      ];
      contexts =
        map
          (n: {
            name = n;
            context = {
              cluster = "c";
              user = "u";
            };
          })
          [
            "dev"
            "prod"
          ];
    }
  );
in
{
  apps-preamble = pkgs.runCommand "nxube-check-apps-preamble" { } ''
    export KUBECONFIG=${kubeconfig} HOME=$PWD
    unset HTTPS_PROXY https_proxy NO_PROXY no_proxy
    expect() { # expect <code> <stderr-regex> <args...>
      local code=$1 re=$2; shift 2
      set +e; "$@" >out 2>err; local got=$?; set -e
      if [ "$got" != "$code" ] || ! grep -Eq -- "$re" err; then
        echo "FAIL: $* -> exit $got (want $code), stderr:"; cat err; exit 1
      fi
      echo "ok: exit $code: $(grep -E -- "$re" err | head -1)"
    }

    # Spec: release declares prod, current context is dev -> exit 7, both named.
    expect 7 "current context is .dev. but release .web. targets .prod." ${deploy}

    # --context skips the guard; the unreachable server then gives exit 3.
    expect 3 "cannot reach the API server https://10.77.0.10:1" ${deploy} --context dev --timeout 1s

    # Usage errors.
    expect 2 "unknown option .--frobnicate." ${deploy} --frobnicate
    expect 2 "--output must be text or json" ${deploy} --output yaml
    ${deploy} --help | grep -q "Exit codes:"

    # Spec: HTTPS_PROXY set and the API server not in NO_PROXY -> warning.
    export HTTPS_PROXY=http://10.77.0.1:3128
    expect 3 "API server host .10\.77\.0\.10. is not matched by NO_PROXY" ${deploy} --context prod
    NO_PROXY=localhost,.svc expect 3 "is not matched by NO_PROXY" ${deploy} --context prod

    # Covered by CIDR, exact IP, wildcard: no warning.
    for np in 10.0.0.0/8 10.77.0.0/16 10.77.0.10 "*" "localhost, 10.77.0.10:6443"; do
      NO_PROXY="$np" ${deploy} --context prod 2>err || true
      if grep -q "NO_PROXY" err; then echo "FAIL: warned with NO_PROXY=$np"; cat err; exit 1; fi
      echo "ok: no warning with NO_PROXY=$np"
    done
    # 10.78.0.0/16 does not cover 10.77.0.10.
    NO_PROXY=10.78.0.0/16 expect 3 "not matched by NO_PROXY" ${deploy} --context prod
    touch $out
  '';
}
