#!/usr/bin/env bash
# Produce every documented exit code of the apps against a real cluster and
# check the --output json document of each run (task 5.16). Uses the release
# variants in ./flake.nix (namespace nxube-exit-codes, removed at the end).
#
#   tests/cluster/exit-codes.sh            # current kubeconfig context
#
# Needs nix, a kubeconfig whose current context is the test cluster, and
# whatever proxy variables the machine needs to fetch nixpkgs. kubectl comes
# from nxube's nixpkgs when it is not on PATH.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The checks below query the cluster with kubectl, using the same kubeconfig
# as the apps. Use kubectl from PATH, or else the one from nxube's nixpkgs.
type -P kubectl >/dev/null || PATH="$(nix build --no-link --print-out-paths --inputs-from "$repo" nixpkgs#kubectl.out)/bin:$PATH"

# Build every app once, so the runs below start instantly.
declare -A app
for r in v1 v2 invalid failing-job slow other-context; do
  for a in diff validate deploy destroy; do
    out=$(nix build --no-link --print-out-paths --override-input nxube "path:$repo" "$here#$r.$a")
    app[$r.$a]=$(echo "$out"/bin/*)
  done
done
# Use jq from PATH, or else the one from nxube's nixpkgs. Check with type -P:
# command -v would also find a jq function.
type -P jq >/dev/null || PATH="$(nix build --no-link --print-out-paths --inputs-from "$repo" nixpkgs#jq.bin)/bin:$PATH"

failures=0
# expect <code> <label> <jq-check> <release.action> [args...]
expect() {
  local code=$1 label=$2 check=$3 ra=$4 got
  shift 4
  set +e
  "${app[$ra]}" --output json "$@" >"$work/out.json" 2>"$work/err"
  got=$?
  set -e
  if [[ $got != "$code" ]]; then
    echo "FAIL $label: exit $got, want $code"; sed 's/^/  | /' "$work/err"; failures=$((failures + 1)); return
  fi
  if ! jq -e --argjson code "$code" ".exitCode == \$code and ($check)" "$work/out.json" >/dev/null; then
    echo "FAIL $label: JSON check failed: $check"; jq -c . "$work/out.json" || cat "$work/out.json"
    failures=$((failures + 1)); return
  fi
  echo "ok   exit $code: $label ($(jq -r .outcome "$work/out.json"))"
}
has() { echo "any(.resources[]; .action == \"$1\" and .kind == \"$2\" and .name == \"$3\")"; }

"${app[v1.destroy]}" --yes >/dev/null 2>&1 || true

expect 1 "diff before the first deploy" "$(has create ConfigMap a)" v1.diff
expect 0 "deploy" "$(has applied ConfigMap a) and $(has applied ConfigMap b)" v1.deploy
expect 0 "diff without changes" '[.resources[].action] | all(. == "unchanged")' v1.diff
expect 1 "diff lists a change and a prune" "$(has change ConfigMap a) and $(has prune ConfigMap b)" v2.diff
expect 0 "validate" '[.resources[].action] | all(. == "valid")' v1.validate
expect 2 "usage error" '.outcome == "usage-error"' v1.deploy --frobnicate
printf 'apiVersion: v1\nkind: Config\nclusters: [{name: c, cluster: {server: "https://127.0.0.1:1"}}]\nusers: [{name: u, user: {token: t}}]\ncontexts: [{name: x, context: {cluster: c, user: u}}]\ncurrent-context: x\n' >"$work/kubeconfig"
expect 3 "cluster unreachable" '.outcome == "unreachable"' v1.diff --kubeconfig "$work/kubeconfig" --context x
expect 4 "invalid resource" "$(has invalid Service bad)" invalid.validate
expect 4 "deploy of an invalid resource" '.outcome == "failed"' invalid.deploy
expect 5 "failing pre-deploy Job" '.outcome == "timeout"' failing-job.deploy

# Exit 6: a deploy runs (its Job sleeps), a second one finds the lock.
"${app[slow.deploy]}" >"$work/slow.log" 2>&1 &
slow=$!
for _ in $(seq 30); do
  kubectl get lease -n default nxube-lock-nxube-exit-codes-ec >/dev/null 2>&1 && break
  sleep 1
done
expect 6 "lock held by another run" '.outcome == "locked"' v1.deploy
wait "$slow" || { echo "FAIL the slow deploy itself failed"; cat "$work/slow.log"; failures=$((failures + 1)); }

expect 7 "context mismatch" '.outcome == "context-mismatch"' other-context.deploy
expect 0 "destroy" "$(has deleted ConfigMap a)" v1.destroy --yes
# Empty when the namespace is gone; any other kubectl error stops the script.
ns_phase=$(kubectl get namespace nxube-exit-codes --ignore-not-found -o jsonpath='{.status.phase}')
if [[ -n $ns_phase && $ns_phase != Terminating ]]; then
  echo "FAIL namespace nxube-exit-codes still exists ($ns_phase)"; failures=$((failures + 1))
fi

if ((failures)); then
  echo "$failures failure(s)"
  exit 1
fi
echo "all exit codes produced"
