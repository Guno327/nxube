#!/usr/bin/env bash
# End-to-end test against a real cluster (task 7.1): deploy the web-app +
# redis example from flake revisions, change values and redeploy, then deploy
# the previous revision again. After each deploy, the release's resources in
# the cluster must match the render of that revision (including pruning) and
# `diff` must exit 0.
#
#   tests/cluster/revisions.sh        (from the repository root)
#
# Needs nix and git, and a kubeconfig whose current context is the test
# cluster; the checks use it too. kubectl and jq come from nxube's nixpkgs when
# they are not on PATH. Namespace `nxube-e2e`: removed at the end of a passing
# run, left in place for inspection when the run fails, and removed at the
# start of the next run. A stale lock of a killed run (a lease in `default`,
# not in the namespace) is cleared by the first deploy's --force-unlock; a
# live lock stops the script before it touches anything. The lock exists only
# while an app of another run is deploying, testing or destroying, so this
# check does not catch every run in progress: run one at a time.
set -euo pipefail

repo=$(pwd)
[[ -f $repo/flake.nix && -d $repo/examples/web-app ]] || { echo "run from the nxube repository root" >&2; exit 2; }
ns=nxube-e2e
work=$(mktemp -d)   # the test project's Git work tree
trap 'rm -rf "$work"' EXIT
logs=$(mktemp -d)   # app output, kept out of the project's commits
trap 'rm -rf "$work" "$logs"' EXIT
git() { command git -C "$work" -c user.name=nxube-e2e -c user.email=nxube-e2e@example.invalid "$@"; }
type -P kubectl >/dev/null || PATH="$(nix build --no-link --print-out-paths --inputs-from "$repo" nixpkgs#kubectl.out)/bin:$PATH"
type -P jq >/dev/null || PATH="$(nix build --no-link --print-out-paths --inputs-from "$repo" nixpkgs#jq.bin)/bin:$PATH"

# remove_namespace: delete $ns if it exists, and wait until it is gone.
remove_namespace() {
  local left
  # Empty when the namespace is gone.
  left=$(kubectl get namespace "$ns" --ignore-not-found -o name) ||
    { echo "FAIL: could not query namespace $ns"; exit 1; }
  [[ -z $left ]] && return 0
  kubectl delete namespace "$ns" --ignore-not-found --wait=false >/dev/null ||
    { echo "FAIL: could not delete namespace $ns"; exit 1; }
  kubectl wait --for=delete "namespace/$ns" --timeout=120s >/dev/null ||
    { echo "FAIL: namespace $ns still present after 120 s"; exit 1; }
}
# A live lock means another run's app is deploying, testing or destroying:
# stop before touching its namespace. A stale lock (a killed run) is left for
# the first deploy's --force-unlock. Between its apps (setup, evaluation,
# checks), another run holds no lock and this check passes: run one at a time.
lease=$(kubectl get lease -n default "nxube-lock-$ns-shop" --ignore-not-found -o json) ||
  { echo "FAIL: could not query the lock lease"; exit 1; }
if [[ -n $lease ]]; then
  # jq -e: 0 = live, 1 = stale; anything else (a lease without times) fails
  # closed, as the app would fail on it too.
  live=0
  jq -e --argjson now "$(date -u +%s)" '
    ((.spec.renewTime // .spec.acquireTime) | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601)
    + (.spec.leaseDurationSeconds // 60) >= $now' <<<"$lease" >/dev/null 2>&1 || live=$?
  if ((live == 0)); then
    echo "FAIL: the release is locked; if no other run is going, wait a minute and run again"
    exit 1
  elif ((live != 1)); then
    echo "FAIL: could not read the lock lease default/nxube-lock-$ns-shop:"; echo "$lease"
    exit 1
  fi
fi
# A failed earlier run leaves its namespace behind.
remove_namespace

# A project with the example packages; real images replace the example's.
mkdir -p "$work/packages"
cp -r "$repo/examples/web-app" "$repo/examples/redis" "$work/packages/"
cat >"$work/flake.nix" <<EOF
{
  inputs.nxube.url = "path:$repo";
  inputs.nixpkgs.follows = "nxube/nixpkgs";
  outputs = { nixpkgs, nxube, ... }: nxube.lib.mkFlake {
    inherit nixpkgs;
    systems = [ "x86_64-linux" ];
    releases.shop = ./release.nix;
  };
}
EOF
release() { # release <values>
  cat >"$work/release.nix" <<EOF
{
  namespace = { name = "$ns"; create = true; };
  deploy.timeout = "3m";
  instances.storefront = {
    package = ./packages/web-app/package.nix;
    values = { image = "nginxinc/nginx-unprivileged:1.29"; $1 };
  };
}
EOF
}

release 'replicas = 2; env.LOG_LEVEL = "info";'
git init -q -b main
git add -A
nix flake lock "$work" 2>"$logs/lock.log" || { cat "$logs/lock.log"; echo "FAIL: nix flake lock"; exit 1; }
git add -A
git commit -q -m "two replicas, persistent redis"
rev1=$(git rev-parse HEAD)

release 'autoscaling = { enable = true; minReplicas = 3; maxReplicas = 5; }; env.LOG_LEVEL = "warn"; redis.persistence = false;'
git commit -q -am "autoscaling, warn logging, redis without persistence"
rev2=$(git rev-parse HEAD)

# verify <rev>: cluster state matches the render of <rev>; diff exits 0.
verify() {
  local ref="git+file://$work?rev=$1" out want got live code=0
  out=$(nix build --no-link --print-out-paths "$ref#shop")
  want=$(jq -r '.items[] | select(.kind != "Job" and .kind != "Namespace") | "\(.kind)/\(.metadata.name)"' "$out/all.json" | sort)
  got=$(kubectl -n "$ns" get deployments,statefulsets,services,persistentvolumeclaims,horizontalpodautoscalers,configmaps,ingresses \
    -l app.kubernetes.io/managed-by=nxube -o json | jq -r '.items[] | "\(.kind)/\(.metadata.name)"' | sort)
  [[ $want == "$got" ]] || { echo "FAIL: resources differ from ${1:0:7}:"; diff <(echo "$want") <(echo "$got") || true; exit 1; }
  live=$(kubectl -n "$ns" get deployment storefront -o json)
  jq -e --argjson live "$live" '[.items[] | select(.kind == "Deployment")][0] as $d
    | ($d.spec.template.spec.containers[0].env == $live.spec.template.spec.containers[0].env)
      and ($d.spec.replicas == null or $d.spec.replicas == $live.spec.replicas)' "$out/all.json" >/dev/null ||
    { echo "FAIL: Deployment fields differ from ${1:0:7}"; exit 1; }
  nix run "$ref#shop.diff" >/dev/null 2>&1 || code=$?
  ((code == 0)) || { echo "FAIL: diff exits $code after deploying ${1:0:7}"; exit 1; }
  echo "ok: ${1:0:7} matches the cluster ($(tr '\n' ' ' <<<"$got")), diff exits 0"
}

# deploy <rev> [app options]
deploy() {
  local rev=$1
  shift
  nix run "git+file://$work?rev=$rev#shop.deploy" -- "$@" >/dev/null 2>"$logs/deploy.log" ||
    { cat "$logs/deploy.log"; echo "FAIL: deploy of ${rev:0:7}"; exit 1; }
}

# --force-unlock removes only a stale lock (one a killed run left behind).
deploy "$rev1" --force-unlock && verify "$rev1"
deploy "$rev2" && verify "$rev2"   # HPA created, PVC pruned
deploy "$rev1" && verify "$rev1"   # HPA pruned, PVC back, replicas taken back from the HPA
# Not `test && echo ok`: set -e ignores a failure on the left of &&.
nix run "git+file://$work?rev=$rev1#shop.test" -- --output json >"$logs/test.json" 2>"$logs/test.log" ||
  { cat "$logs/test.log" "$logs/test.json"; echo "FAIL: test phase"; exit 1; }
# A release without test resources also exits 0: require tests that ran.
passed=$(jq '[.resources[] | select(.phase == "test" and .action == "passed")] | length' "$logs/test.json") ||
  { cat "$logs/test.log" "$logs/test.json"; echo "FAIL: the test phase did not write a JSON document"; exit 1; }
((passed > 0)) || { cat "$logs/test.log" "$logs/test.json"; echo "FAIL: the test phase ran no tests"; exit 1; }
echo "ok: test phase passes ($passed test resources)"
nix run "git+file://$work?rev=$rev1#shop.destroy" -- --yes >/dev/null 2>"$logs/destroy.log" ||
  { cat "$logs/destroy.log"; echo "FAIL: destroy"; exit 1; }
# Destroy must remove the namespace: gone, or Terminating until it is gone.
ns_phase=$(kubectl get namespace "$ns" --ignore-not-found -o jsonpath='{.status.phase}') ||
  { echo "FAIL: could not query namespace $ns"; exit 1; }
[[ -z $ns_phase || $ns_phase == Terminating ]] || { echo "FAIL: destroy left namespace $ns ($ns_phase)"; exit 1; }
kubectl wait --for=delete "namespace/$ns" --timeout=120s >/dev/null ||
  { echo "FAIL: namespace $ns still present 120 s after destroy"; exit 1; }
echo "ok: destroyed; all revision checks passed"
