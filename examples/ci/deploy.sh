#!/usr/bin/env bash
# CI job for one release (docs: Using nxube in CI): check the flake, validate
# against the cluster, show the diff, and deploy only when something changed.
#   examples/ci/deploy.sh <release>
# Needs nix, jq and a kubeconfig ($KUBECONFIG). Writes one JSON file per step
# to $REPORT_DIR (default: ./nxube-report) for the CI system to keep.
set -euo pipefail

release=${1:?usage: deploy.sh <release>}
report=${REPORT_DIR:-nxube-report}
mkdir -p "$report"

# Evaluates and renders every release; nothing touches the cluster.
nix flake check

# run <step>: run the release's app with JSON output and return its exit code.
run() {
  local step=$1 code=0
  shift
  nix run ".#${release}.${step}" -- --output json "$@" >"$report/$step.json" || code=$?
  return "$code"
}

# Server-side dry run: admission policies and webhooks see every resource.
code=0
run validate || code=$?
if ((code != 0)); then
  jq -r '.resources[] | select(.action == "invalid") | "invalid: \(.kind) \(.namespace // "-")/\(.name): \(.message)"' \
    "$report/validate.json"
  exit "$code"
fi

# 0: nothing to do; 1: changes pending; anything else: failed.
code=0
run diff || code=$?
case $code in
  0)
    echo "release $release is up to date"
    exit 0
    ;;
  1) ;;
  *) exit "$code" ;;
esac
jq -r '.resources[] | select(.action != "unchanged") | "\(.action)\t\(.kind) \(.namespace // "-")/\(.name)"' \
  "$report/diff.json"

# A resource with an immutable change needs --recreate, which deletes it
# first: leave that decision to a person.
if jq -e 'any(.resources[]; .action == "recreate")' "$report/diff.json" >/dev/null; then
  echo "immutable fields change; run the deploy with --recreate by hand" >&2
  exit 4
fi

# Exit code 6: another deploy holds the lock; the CI system may retry later.
run deploy
run test
