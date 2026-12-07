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
  apps = import ../lib/apps.nix { inherit lib pkgs; };
  core = lib.getExe apps.core;

  # The app with a fake kubectl (tests/fixtures/apps/kubectl) first on PATH.
  stubbed = lib.getExe (
    pkgs.writeShellApplication {
      name = "nxube-app";
      runtimeInputs = [
        (pkgs.writeShellScriptBin "kubectl" (builtins.readFile ./fixtures/apps/kubectl))
      ]
      ++ apps.runtimeInputs;
      text = builtins.readFile ../apps/nxube-app.sh;
    }
  );
  # Release `tls': installs a CRD and a custom resource of its kind.
  crdRender =
    let
      certManagerCRDs = import ./fixtures/crds/cert-manager-certificate.nix;
    in
    nxube.renderRelease { inherit pkgs; } {
      name = "tls";
      config =
        (nxube.evalRelease {
          modules = [
            {
              name = "tls";
              namespace = "apps";
              crds = [ (nxube.crd.fromNix certManagerCRDs) ];
              manifests = certManagerCRDs;
              resources."certificates.cert-manager.io".web-tls.spec = {
                secretName = "web-tls";
                issuerRef.name = "ca";
              };
            }
          ];
        }).config;
    };
  # Release `web' with nothing in any phase (an emptied phase is pruned).
  emptyRender = nxube.renderRelease { inherit pkgs; } {
    name = "web";
    config =
      (nxube.evalRelease {
        modules = [
          {
            name = "web";
            namespace = "apps";
          }
        ];
      }).config;
  };
  # Release `web': owned namespace apps, a ConfigMap, a Deployment, a Job
  # a StatefulSet, a Job that is deleted once finished (ttl 0), one that is
  # kept, and a test Job.
  webRender = nxube.renderRelease { inherit pkgs; } {
    name = "web";
    config =
      (nxube.evalRelease {
        modules = [
          (
            { lib, ... }:
            let
              job = ttl: {
                metadata.annotations."nxube.dev/timeout" = "4s";
                spec = {
                  ttlSecondsAfterFinished = ttl;
                  template.spec = {
                    restartPolicy = "Never";
                    containers = [
                      {
                        name = "c";
                        image = "busybox";
                      }
                    ];
                  };
                };
              };
            in
            {
              name = "web";
              namespace = {
                name = "apps";
                create = true;
              };
              resources.configmaps.settings.data.a = "1";
              resources.deployments.web.spec = {
                selector.matchLabels.app = "web";
                template.metadata.labels.app = "web";
                template.spec.containers = [
                  {
                    name = "c";
                    image = "nginx";
                  }
                ];
              };
              resources.statefulsets.db.spec = {
                serviceName = "db";
                selector.matchLabels.app = "db";
                template.metadata.labels.app = "db";
                template.spec.containers = [
                  {
                    name = "c";
                    image = "busybox";
                  }
                ];
              };
              resources.jobs.migrate = job 0;
              resources.jobs.seed = job null;
              resources.jobs.smoke = lib.recursiveUpdate (job null) {
                metadata.annotations."nxube.dev/phase" = "test";
              };
            }
          )
        ];
      }).config;
  };

  # Task 5.2: secrets from a file and from the environment.
  secretRender = nxube.renderRelease { inherit pkgs; } {
    name = "sec";
    config =
      (nxube.evalRelease {
        modules = [
          {
            name = "sec";
            resources.secrets.db = {
              data.password = nxube.secretRef { file = "/build/secrets/db-password"; };
              stringData.token = nxube.secretRef { env = "API_TOKEN"; };
            };
            resources.secrets.plain.stringData.x = nxube.secretRef { file = "/build/secrets/db-password"; };
            secrets.literal = "allow";
            resources.secrets.literal.stringData.y = "kept";
          }
        ];
      }).config;
  };

  # A reference to `release', which is a variable of the app itself but not
  # in the environment.
  shellVarRender = nxube.renderRelease { inherit pkgs; } {
    name = "shv";
    config =
      (nxube.evalRelease {
        modules = [
          {
            name = "shv";
            resources.secrets.s.stringData.x = nxube.secretRef { env = "release"; };
          }
        ];
      }).config;
  };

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
  apps-preamble = pkgs.runCommand "nxube-check-apps-preamble" { nativeBuildInputs = [ pkgs.jq ]; } ''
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
    # A missing option value is a usage error too (not bash's exit 1).
    expect 2 "--kubeconfig needs a file" ${deploy} --kubeconfig
    expect 2 "--context needs a name" ${deploy} --context
    expect 2 "--output needs text or json" ${deploy} --output
    expect 2 "--timeout needs a duration" ${deploy} --timeout
    ${deploy} --help | grep -q "Exit codes:"
    ${deploy} --help | grep -q "readiness timeout per resource"

    # An inherited XDG_RUNTIME_DIR that is not writable (e.g. root's, after su)
    # or missing: the scratch directory falls back to /dev/shm or TMPDIR.
    mkdir readonly && chmod 555 readonly
    XDG_RUNTIME_DIR=$PWD/readonly ${deploy} --help | grep -q "Exit codes:"
    XDG_RUNTIME_DIR=/nonexistent ${deploy} --help | grep -q "Exit codes:"
    echo "ok: unwritable XDG_RUNTIME_DIR falls back"

    # Spec: HTTPS_PROXY set and the API server not in NO_PROXY -> warning.
    export HTTPS_PROXY=http://10.77.0.1:3128
    expect 3 "API server host .10\.77\.0\.10. is not matched by NO_PROXY" ${deploy} --context prod
    NO_PROXY=localhost,.svc expect 3 "is not matched by NO_PROXY" ${deploy} --context prod

    # Covered by CIDR, exact IP, wildcard: no warning.
    for np in 10.0.0.0/8 10.77.0.0/16 10.77.0.10 "*" "localhost, 10.77.0.10:1" "LOCALHOST,10.77.0.10:1"; do
      NO_PROXY="$np" ${deploy} --context prod 2>err || true
      if grep -q "NO_PROXY" err; then echo "FAIL: warned with NO_PROXY=$np"; cat err; exit 1; fi
      echo "ok: no warning with NO_PROXY=$np"
    done
    # --output json (D16): stdout is exactly one document, also on failures.
    json() { # json <code> <outcome> <args...>
      local code=$1 outcome=$2; shift 2
      set +e; ${deploy} --output json "$@" >out.json 2>err; local got=$?; set -e
      jq -e --argjson c "$code" --arg o "$outcome" \
        '.release == "web" and .app == "deploy" and .exitCode == $c and .outcome == $o and .resources == []' out.json >/dev/null &&
        [ "$got" = "$code" ] || { echo "FAIL: json $*: exit $got"; cat out.json err; exit 1; }
      echo "ok: json exit $code $outcome"
    }
    json 7 context-mismatch
    json 3 unreachable --context dev --timeout 1s
    json 2 usage-error --frobnicate
    json 2 usage-error --timeout

    # 10.78.0.0/16 does not cover 10.77.0.10.
    NO_PROXY=10.78.0.0/16 expect 3 "not matched by NO_PROXY" ${deploy} --context prod
    # An entry with another port does not match (the server is on port 1).
    NO_PROXY=10.77.0.10:6443 expect 3 "not matched by NO_PROXY" ${deploy} --context prod

    # Go's NO_PROXY rules (kubectl's): loopback and localhost never go through
    # the proxy; ".example.com" matches subdomains only; IPv6 CIDRs work.
    proxied() { # proxied <yes|no> <server> <NO_PROXY>
      jq --arg s "$2" '.clusters[0].cluster.server = $s' ${kubeconfig} >kc.json
      KUBECONFIG=$PWD/kc.json NO_PROXY="$3" ${deploy} --context prod 2>err || true
      if grep -q "not matched by NO_PROXY" err; then got=yes; else got=no; fi
      [ "$got" = "$1" ] || { echo "FAIL: server $2, NO_PROXY=$3: warned $got, want $1"; cat err; exit 1; }
      echo "ok: server $2, NO_PROXY=$3: warned $got"
    }
    proxied no https://127.0.0.1:6443 ""
    proxied no https://localhost:6443 ""
    proxied no "https://[::1]:6443" ""
    proxied yes https://example.com:6443 .example.com
    proxied no https://api.example.com:6443 .example.com
    proxied no https://api.example.com:6443 "*.example.com"
    proxied no https://example.com:6443 example.com
    proxied no https://api.example.com example.com:443
    proxied yes https://api.example.com example.com:6443
    proxied no "https://[fd00::10]:6443" fd00::/64
    proxied no "https://[fd00::10]:6443" fd00:0:0:0::/48
    proxied yes "https://[fd00::10]:6443" fd01::/64
    proxied no "https://[fd00::10]:6443" fc00::/7
    proxied yes "https://[fe00::10]:6443" fc00::/7
    proxied no "https://[fd00::10]:6443" fd00::10
    proxied no "https://[fd00::10]:6443" "[fd00::10]:6443"
    proxied yes "https://[fd00::10]:6443" fd00::11
    touch $out
  '';

  # Failure handling, against a fake kubectl: each scenario answers some
  # kubectl calls (the rest succeed silently) and the log records every call.
  apps-failures = pkgs.runCommand "nxube-check-apps-failures" { nativeBuildInputs = [ pkgs.jq ]; } ''
    export HOME=$PWD
    unset HTTPS_PROXY https_proxy NO_PROXY no_proxy
    web=${webRender}
    # run <code> <stderr-regex> <scenario> <release-dir> <args...>
    run() {
      local code=$1 re=$2 scenario=$3 dir=$4; shift 4
      : >log
      set +e
      STUB=$PWD/$scenario.sh STUB_LOG=$PWD/log NXUBE_RELEASE_DIR=$dir timeout 60 ${stubbed} "$@" >out 2>err
      local got=$?
      set -e
      if [ "$got" != "$code" ] || ! grep -Eq -- "$re" err; then
        echo "FAIL: $scenario: $* -> exit $got (want $code), stderr:"; cat err; echo "calls:"; cat log; exit 1
      fi
      echo "ok: $scenario: $*: exit $code: $(grep -E -- "$re" err | head -1)"
    }
    # called <regex>, never <regex>: assertions on the kubectl call log.
    called() { grep -Eq -- "$1" log || { echo "FAIL: no call matching $1:"; cat log; exit 1; }; }
    never() { if grep -Eq -- "$1" log; then echo "FAIL: unexpected call matching $1:"; cat log; exit 1; fi; }

    # Jobs complete at once; no ApplySet exists yet.
    cat >ok.sh <<'EOF'
    case $args in
      "get job "*) echo '{"status":{"conditions":[{"type":"Complete","status":"True"}]}}'; exit 0 ;;
    esac
    EOF

    # Durations: Go forms and bare numbers are refused before the cluster is
    # contacted (usage error); so is an annotation edited past the eval check.
    for t in 1m30s 1.5m abcs 30 0s; do
      run 2 "invalid --timeout .$t." ok $web deploy --timeout $t
      never "^kubectl version"
    done
    run 0 "deployed" ok $web deploy --timeout 90s
    mkdir bad && cp -r $web/. bad/ && chmod -R u+w bad
    sed -i 's|nxube.dev/timeout: 4s|nxube.dev/timeout: 1m30s|' bad/main.yaml
    grep -q 1m30s bad/main.yaml
    run 4 "Job/migrate has nxube.dev/timeout \"1m30s\"" ok bad deploy
    never "^kubectl apply.*--applyset"

    # Listing the members of an ApplySet fails (namespace-scoped RBAC, or a
    # kind no longer served): every action stops instead of taking the
    # release for empty; destroy deletes nothing, ApplySet parents included.
    cat >list-forbidden.sh <<'EOF'
    case $args in
      "get secret nxube-web-main "*) echo '{"metadata":{"labels":{"applyset.kubernetes.io/id":"applyset-abc-v1"},"annotations":{"applyset.kubernetes.io/contains-group-kinds":"ConfigMap,Deployment.apps"}}}'; exit 0 ;;
      "get ConfigMap,Deployment.apps -A "*) echo 'Error from server (Forbidden): configmaps is forbidden: cannot list at the cluster scope' >&2; exit 1 ;;
      "get namespace apps -o jsonpath"*) printf web; exit 0 ;;
    esac
    EOF
    run 4 "could not list the resources of phase main" list-forbidden $web destroy --yes
    never "^kubectl delete"
    run 4 "could not list the resources of phase main" list-forbidden $web diff
    run 4 "could not list the resources of phase main" list-forbidden $web deploy
    never "^kubectl apply.*--applyset=secret/nxube-web-main"

    # Failed kubectl calls end with exit 4, never 1 ("changes pending").
    # The lock holder releases its Lease between our create and get: retry.
    cat >lease-race.sh <<'EOF'
    case $args in
      "create -f -"*) if [ ! -e lease-taken ]; then touch lease-taken; cat >/dev/null; echo 'Error from server (AlreadyExists): leases "x" already exists' >&2; exit 1; fi ;;
      "get lease "*"--ignore-not-found"*) exit 0 ;;
    esac
    . ./ok.sh
    EOF
    run 0 "deployed" lease-race $web deploy
    [ "$(grep -c '^kubectl create -f -' log)" = 2 ] || { echo "FAIL: want two lock creates"; cat log; exit 1; }
    cat >lease-flaps.sh <<'EOF'
    case $args in
      "create -f -"*) cat >/dev/null; echo 'Error from server (AlreadyExists): leases "x" already exists' >&2; exit 1 ;;
      "get lease "*"--ignore-not-found"*) exit 0 ;;
    esac
    EOF
    run 6 "could not take lock lease default/nxube-lock\.apps\.web:" lease-flaps $web deploy
    cat >ns-delete-fails.sh <<'EOF'
    case $args in
      "get namespace apps -o jsonpath"*) printf web; exit 0 ;;
      "delete namespace apps "*) echo 'error: timed out waiting for the condition on namespaces/apps' >&2; exit 1 ;;
    esac
    EOF
    run 4 "could not delete namespace apps" ns-delete-fails $web destroy --yes --output json
    jq -e '.outcome == "failed" and .exitCode == 4' out >/dev/null || { echo "FAIL: json"; cat out; exit 1; }
    cat >unlock-fails.sh <<'EOF'
    case $args in
      "create -f -"*) cat >/dev/null; echo 'Error from server (AlreadyExists): leases "x" already exists' >&2; exit 1 ;;
      "get lease "*) echo '{"spec":{"holderIdentity":"gone","leaseDurationSeconds":60,"renewTime":"2020-01-01T00:00:00.000000Z"}}'; exit 0 ;;
      "delete lease "*) echo 'Error from server (Forbidden): cannot delete leases' >&2; exit 1 ;;
    esac
    EOF
    run 4 "could not remove the stale lock lease" unlock-fails $web deploy --force-unlock
    cat >failed-job-stays.sh <<'EOF'
    case $args in
      "get job seed "*) echo '{"status":{"conditions":[{"type":"Failed","status":"True"}]}}'; exit 0 ;;
      "delete job seed "*) echo 'Error from server (Forbidden): cannot delete jobs' >&2; exit 1 ;;
    esac
    . ./ok.sh
    EOF
    run 4 "could not delete the failed job/seed" failed-job-stays $web deploy

    # An emptied phase is pruned member by member: a failed delete fails the
    # deploy instead of being recorded as pruned.
    cat >prune-fails.sh <<'EOF'
    case $args in
      "get secret nxube-web-main "*) echo '{"metadata":{"labels":{"applyset.kubernetes.io/id":"applyset-abc-v1"},"annotations":{"applyset.kubernetes.io/contains-group-kinds":"ConfigMap"}}}'; exit 0 ;;
      "get ConfigMap -A "*) echo '{"items":[{"apiVersion":"v1","kind":"ConfigMap","metadata":{"name":"settings","namespace":"apps"}}]}'; exit 0 ;;
      "delete ConfigMap/settings "*) echo 'Error from server (Forbidden): cannot delete configmaps' >&2; exit 1 ;;
    esac
    EOF
    run 4 "phase main: could not prune ConfigMap/settings" prune-fails ${emptyRender} deploy --output json
    jq -e '.resources == []' out >/dev/null || { echo "FAIL: recorded a failed prune"; cat out; exit 1; }

    # Job waits: a Job with ttlSecondsAfterFinished may be gone once it
    # finished; one without was deleted by someone; read errors are retried,
    # and only persistent ones fail (exit 4, not a timeout).
    # migrate (ttl 0) is seen running, then is gone: its events (events.json)
    # decide, matched by its UID; an event of an older Job of that name is not.
    cat >ttl-gone.sh <<'EOF'
    case $args in
      "get job migrate -n apps -o jsonpath"*) printf u1; exit 0 ;;
      "get job migrate "*)
        n=$(cat migrate.n 2>/dev/null || echo 0); n=$((n + 1)); echo $n >migrate.n
        if [ $n -le 2 ]; then echo '{"metadata":{"uid":"u1"},"status":{}}'; exit 0; fi
        echo 'Error from server (NotFound): jobs.batch "migrate" not found' >&2; exit 1 ;;
      "get events -n apps --field-selector involvedObject.kind=Job,involvedObject.name=migrate "*) cat events.json; exit 0 ;;
    esac
    . ./ok.sh
    EOF
    event() { echo "{\"involvedObject\":{\"uid\":\"$1\"},\"reason\":\"$2\"}"; }
    printf '{"items":[%s,%s]}' "$(event u0 BackoffLimitExceeded)" "$(event u1 Completed)" >events.json
    rm -f migrate.n; run 0 "job/migrate completed \(deleted after finishing" ttl-gone $web deploy
    printf '{"items":[%s,%s]}' "$(event u0 Completed)" "$(event u1 BackoffLimitExceeded)" >events.json
    rm -f migrate.n; run 5 "job/migrate failed \(BackoffLimitExceeded\)" ttl-gone $web deploy
    never "^kubectl apply.*--applyset=secret/nxube-web-post-deploy"
    printf '{"items":[%s]}' "$(event u0 Completed)" >events.json
    rm -f migrate.n; run 5 "no event tells how it ended \(events can be missing" ttl-gone $web deploy
    [ "$(grep -c '^kubectl get events' log)" = 3 ] || { echo "FAIL: want 3 reads of the events"; cat log; exit 1; }
    printf '{"items":[{"involvedObject":{"uid":"u1"},"type":"Warning","reason":"SomethingNew"}]}' >events.json
    rm -f migrate.n; run 5 "without a Completed event; its warnings: SomethingNew" ttl-gone $web deploy

    # The Job finished and was deleted before its wait began (it waited
    # behind slower resources): never seen by the wait, it is judged by the
    # UID read right after the apply.
    cat >ttl-unseen.sh <<'EOF'
    case $args in
      "get job migrate -n apps -o jsonpath"*) printf u1; exit 0 ;;
      "get job migrate "*) echo 'Error from server (NotFound): jobs.batch "migrate" not found' >&2; exit 1 ;;
      "get events -n apps --field-selector involvedObject.kind=Job,involvedObject.name=migrate "*) cat events.json; exit 0 ;;
    esac
    . ./ok.sh
    EOF
    printf '{"items":[%s]}' "$(event u1 Completed)" >events.json
    run 0 "job/migrate completed \(deleted after finishing" ttl-unseen $web deploy
    printf '{"items":[%s]}' "$(event u1 DeadlineExceeded)" >events.json
    run 5 "job/migrate failed \(DeadlineExceeded\)" ttl-unseen $web deploy
    cat >job-deleted.sh <<'EOF'
    case $args in
      "get job seed -n apps -o json"*) echo 'Error from server (NotFound): jobs.batch "seed" not found' >&2; exit 1 ;;
    esac
    . ./ok.sh
    EOF
    run 5 "job/seed was deleted before it completed" job-deleted $web deploy
    cat >get-flaky.sh <<'EOF'
    case $args in
      "get job seed -n apps -o json"*) if [ ! -e flaked ]; then touch flaked; echo 'Unable to connect to the server: EOF' >&2; exit 1; fi ;;
    esac
    . ./ok.sh
    EOF
    run 0 "deployed" get-flaky $web deploy
    cat >get-broken.sh <<'EOF'
    case $args in
      "get job seed -n apps -o json"*) echo 'Unable to connect to the server: EOF' >&2; exit 1 ;;
    esac
    . ./ok.sh
    EOF
    run 4 "could not read job/seed \(5 attempts\)" get-broken $web deploy --timeout 1m

    # Immutable changes. The dry run of the whole phase reports several
    # objects in kubectl's aggregate form (no "The", Kind.group); each object
    # is then dry-run alone: several causes, and StatefulSet's Forbidden.
    # With the flag file `badcm`, the ConfigMap is rejected for another reason.
    cat >immutable.sh <<'EOF'
    case $args in
      "apply --server-side --dry-run=server"*"-f -"*)
        item=$(cat)
        case $item in
          *'"name":"web"'*) printf '%s\n' 'The Deployment "web" is invalid: ' '* spec.selector: Invalid value: v1.LabelSelector{}: field is immutable' '* spec.template.metadata.labels: Invalid value: map[string]string{}: field is immutable' >&2; exit 1 ;;
          *'"name":"seed"'*) echo 'The Job "seed" is invalid: spec.template: Invalid value: core.PodTemplateSpec{}: field is immutable' >&2; exit 1 ;;
          *'"name":"db"'*) echo "The StatefulSet \"db\" is invalid: spec: Forbidden: updates to statefulset spec for fields other than 'replicas' and 'template' are forbidden" >&2; exit 1 ;;
          *'"name":"settings"'*) if [ -e badcm ]; then echo 'The ConfigMap "settings" is invalid: data: Too long: must have at most 1048576 bytes' >&2; exit 1; fi ;;
        esac
        exit 0 ;;
      "apply --server-side --dry-run=server"*main*)
        if [ ! -e recreated ]; then
          printf '%s\n' 'Error from server (Invalid): error when serverside-apply "main.json": Deployment.apps "web" is invalid: spec.selector: Invalid value: v1.LabelSelector{}: field is immutable' \
            'Error from server (Invalid): error when serverside-apply "main.json": Job.batch "seed" is invalid: spec.template: Invalid value: core.PodTemplateSpec{}: field is immutable' >&2
          exit 1
        fi ;;
      "delete -f -"*) cat >/dev/null; touch recreated; exit 0 ;;
    esac
    . ./ok.sh
    EOF
    run 4 "rerun with --recreate" immutable $web deploy
    grep -q "Deployment/web -n apps: immutable field spec.selector,spec.template.metadata.labels" err
    grep -q "Job/seed -n apps: immutable field spec.template" err
    grep -q "StatefulSet/db -n apps: immutable field spec would change" err
    never "^kubectl delete"
    touch badcm
    run 4 "Too long" immutable $web diff
    run 4 "rejected the manifests" immutable $web deploy --recreate
    never "^kubectl delete"
    rm badcm
    run 1 "3 recreate" immutable $web diff --output json
    jq -e '[.resources[] | select(.action == "recreate") | .name] | sort == ["db", "seed", "web"]' out >/dev/null ||
      { echo "FAIL: diff recreates"; cat out; exit 1; }
    run 0 "3 recreate" immutable $web validate
    run 0 "deployed" immutable $web deploy --recreate --output json
    [ "$(grep -c '^kubectl delete -f - --cascade=foreground' log)" = 3 ] || { echo "FAIL: want 3 deletes"; cat log; exit 1; }
    jq -e '[.resources[] | select(.action == "recreated") | .name] | sort == ["db", "seed", "web"]' out >/dev/null ||
      { echo "FAIL: deploy recreates"; cat out; exit 1; }

    # diff of a release that adds a CRD and a resource of its kind: the
    # server cannot dry-run the resource yet; it is reported as a create.
    cat >crd-pending.sh <<'EOF'
    case $args in
      "get crd "*) echo 'Error from server (NotFound): customresourcedefinitions "x" not found' >&2; exit 1 ;;
      "apply --server-side --dry-run=server"* | "diff "*)
        for f; do :; done
        if grep -q '"kind":"Certificate"' "$f"; then echo 'error: resource mapping not found: no matches for kind "Certificate" in version "cert-manager.io/v1"' >&2; exit 1; fi
        exit 0 ;;
    esac
    EOF
    run 1 "1 create" crd-pending ${crdRender} diff --output json
    jq -e '.resources | map(select(.kind == "Certificate" and .action == "create")) | length == 1' out >/dev/null ||
      { echo "FAIL: pending custom resource"; cat out; exit 1; }
    # Only NotFound means "not installed"; another error reading the CRD fails.
    cat >crd-forbidden.sh <<'EOF'
    case $args in
      "get crd "*) echo 'Error from server (Forbidden): customresourcedefinitions is forbidden' >&2; exit 1 ;;
    esac
    EOF
    run 4 "could not read crd/certificates.cert-manager.io: Error from server \(Forbidden\)" crd-forbidden ${crdRender} diff
    run 4 "could not read crd/certificates.cert-manager.io" crd-forbidden ${crdRender} validate

    # A live lease of the name older versions use (nxube-lock-<ns>-<release>)
    # also holds the release; a stale one does not.
    cat >legacy-lock.sh <<'EOF'
    case $args in
      "get lease nxube-lock-apps-web "*) cat legacy.json; exit 0 ;;
    esac
    . ./ok.sh
    EOF
    echo "{\"spec\":{\"holderIdentity\":\"old@ci:1\",\"leaseDurationSeconds\":60,\"acquireTime\":\"$(date -u +%Y-%m-%dT%H:%M:%S.000000Z)\",\"renewTime\":\"$(date -u +%Y-%m-%dT%H:%M:%S.000000Z)\"}}" >legacy.json
    run 6 "locked by old@ci:1 since .* \(lease default/nxube-lock-apps-web, taken by an older nxube version\)" legacy-lock $web deploy --output json
    jq -e '.outcome == "locked"' out >/dev/null || { echo "FAIL: json"; cat out; exit 1; }
    never "^kubectl apply"
    echo '{"spec":{"holderIdentity":"old@ci:1","leaseDurationSeconds":60,"renewTime":"2020-01-01T00:00:00.000000Z"}}' >legacy.json
    run 0 "deployed" legacy-lock $web deploy

    # Safety net: a command that fails without a handler (here jq, on a lock
    # lease that is not JSON) ends with exit 4, not its own status (jq: 5,
    # which would read as "timeout").
    cat >lease-garbage.sh <<'EOF'
    case $args in
      "create -f -"*) cat >/dev/null; echo 'Error from server (AlreadyExists): leases "x" already exists' >&2; exit 1 ;;
      "get lease nxube-lock.apps.web "*) echo 'not json'; exit 0 ;;
    esac
    EOF
    run 4 "stopped after an unexpected error \(exit status" lease-garbage $web deploy --output json
    jq -e '.outcome == "failed" and .exitCode == 4' out >/dev/null || { echo "FAIL: json"; cat out; exit 1; }

    # An owned namespace already labelled for another release is not taken over.
    cat >ns-other.sh <<'EOF'
    case $args in
      "get namespace apps --ignore-not-found -o jsonpath"*) printf api; exit 0 ;;
    esac
    . ./ok.sh
    EOF
    run 4 "namespace .apps. belongs to release .api." ns-other $web deploy
    never "^kubectl apply"
    cat >ns-ours.sh <<'EOF'
    case $args in
      "get namespace apps --ignore-not-found -o jsonpath"*) printf web; exit 0 ;;
    esac
    . ./ok.sh
    EOF
    run 0 "deployed" ns-ours $web deploy

    # A test phase that cannot be read fails the test run (it once read as
    # "no test resources", exit 0).
    mkdir badtest && cp -r $web/. badtest/ && chmod -R u+w badtest
    echo 'kind: [unclosed' >badtest/test.yaml
    run 4 "unexpected error" ok badtest test

    # test removes Jobs left by an interrupted run before applying its own.
    run 0 "tests of release .web. passed" ok $web test
    grep -n . log | grep -E "delete -f .*test.runs.json --ignore-not-found --cascade=foreground --wait=true" | head -1 | cut -d: -f1 >del
    grep -n . log | grep -E "apply .*--applyset=secret/nxube-web-test" | head -1 | cut -d: -f1 >apply
    [ -s del ] && [ -s apply ] && [ "$(cat del)" -lt "$(cat apply)" ] || { echo "FAIL: leftover test Jobs not deleted before the apply"; cat log; exit 1; }
    touch $out
  '';

  # Spec: the resolved output holds the values; the store path holds none.
  apps-secrets = pkgs.runCommand "nxube-check-apps-secrets" { nativeBuildInputs = [ pkgs.jq ]; } ''
    export HOME=$PWD
    mkdir -p /build/secrets resolved
    printf 's3cr3t-pw\n' > /build/secrets/db-password
    export API_TOKEN=$'tok:en with spaces\n'
    NXUBE_RELEASE_DIR=${secretRender} ${core} __resolve resolved
    s() { jq -r --arg n "$1" ".items[] | select(.metadata.name == \$n) | $2" resolved/main.json; }
    [ "$(s db '.data.password' | base64 -d)" = "$(printf 's3cr3t-pw\n')" ] || { echo "data not resolved"; jq . resolved/main.json; exit 1; }
    [ "$(s db '.stringData.token')" = 'tok:en with spaces' ] || { echo "stringData not resolved"; exit 1; }
    [ "$(s db '.stringData.token | endswith("\n")')" = true ] || { echo "trailing newline of the variable lost"; exit 1; }
    [ "$(s plain '.stringData.x')" = "$(printf 's3cr3t-pw\n')" ] || { echo "file in stringData not resolved"; exit 1; }
    [ "$(s literal '.stringData.y')" = kept ] || { echo "literal changed"; exit 1; }
    if grep -rq 's3cr3t-pw\|tok:en' ${secretRender}; then echo "secret value in the store"; exit 1; fi
    grep -q 'nxube-secret:v1:' ${secretRender}/main.yaml
    echo "ok: resolved values only in the private copy"

    # A missing source fails with exit 4 and names it.
    unset API_TOKEN
    set +e; NXUBE_RELEASE_DIR=${secretRender} ${core} __resolve resolved 2>err; code=$?; set -e
    [ $code = 4 ] && grep -q 'environment variable API_TOKEN' err || { echo "want exit 4, got $code"; cat err; exit 1; }
    echo "ok: missing source -> exit 4"

    # Only the environment is read, not the app's own variables.
    set +e; NXUBE_RELEASE_DIR=${shellVarRender} ${core} __resolve resolved 2>err; code=$?; set -e
    [ $code = 4 ] && grep -q 'environment variable release' err || { echo "want exit 4, got $code"; cat err; jq . resolved/main.json; exit 1; }
    echo "ok: an unexported shell variable is not a source"
    touch $out
  '';

  # Task 5.17 (D17): the apps run from their closure alone. No script in it
  # invokes nix or reads /nix/var, and the closure holds the pinned tools
  # and the rendered manifests.
  apps-offline =
    let
      apps = map (a: render.${a}) [
        "diff"
        "validate"
        "deploy"
        "test"
        "destroy"
      ];
      closure = pkgs.closureInfo { rootPaths = apps; };
    in
    pkgs.runCommand "nxube-check-apps-offline" { } ''
      for app in ${lib.concatMapStringsSep " " (a: "${a}/bin/*") apps} ${core}; do
        # The app and wrapper scripts: only their own text, store paths aside.
        if sed -E 's#/nix/store/[a-z0-9]{32}-[^/ "\x27]*##g' "$app" | grep -nE '(^|[[:space:];&|(`])nix(-[a-z]+)?([[:space:]]|$)|/nix/var'; then
          echo "FAIL: $app invokes nix or reads /nix/var"; exit 1
        fi
      done
      paths=${closure}/store-paths
      for want in kubectl jq yq-go coreutils util-linux gawk diffutils; do
        grep -q -- "-$want-" $paths || { echo "FAIL: $want missing from the closure"; exit 1; }
      done
      grep -q '^${render}$' $paths || { echo "FAIL: rendered manifests missing from the closure"; exit 1; }
      if grep -qE -- '-nix-[0-9]' $paths; then echo "FAIL: nix itself is in the closure"; grep -E -- '-nix-[0-9]' $paths; exit 1; fi
      echo "ok: $(wc -l < $paths) paths, no nix invocation" | tee $out
    '';
}
