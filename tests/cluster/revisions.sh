#!/usr/bin/env bash
# End-to-end test against a real cluster (task 7.1): deploy the web-app +
# redis example from flake revisions, change values and redeploy, then deploy
# the previous revision again. After each deploy, the release's resources in
# the cluster must match the render of that revision (including pruning) and
# `diff` must exit 0.
#
#   tests/cluster/revisions.sh        (from the repository root)
#
# Needs nix, git, jq, and `sudo k8s kubectl` (Canonical Kubernetes) for the
# checks; the apps use ~/.kube/config. Namespace `nxube-e2e`, removed at the end.
set -euo pipefail

repo=$(pwd)
[[ -f $repo/flake.nix && -d $repo/examples/web-app ]] || { echo "run from the nxube repository root" >&2; exit 2; }
ns=nxube-e2e
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git() { command git -C "$work" -c user.name=nxube-e2e -c user.email=nxube-e2e@example.invalid "$@"; }
kubectl() { sudo k8s kubectl "$@"; }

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
nix flake lock "$work" 2>/dev/null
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

deploy() { nix run "git+file://$work?rev=$1#shop.deploy" >/dev/null 2>"$work/deploy.log" || { cat "$work/deploy.log"; exit 1; }; }

deploy "$rev1" && verify "$rev1"
deploy "$rev2" && verify "$rev2"   # HPA created, PVC pruned
deploy "$rev1" && verify "$rev1"   # HPA pruned, PVC back, replicas taken back from the HPA
# Not `test && echo ok`: set -e ignores a failure on the left of &&.
nix run "git+file://$work?rev=$rev1#shop.test" 2>"$work/test.log" ||
  { cat "$work/test.log"; echo "FAIL: test phase"; exit 1; }
echo "ok: test phase passes"
nix run "git+file://$work?rev=$rev1#shop.destroy" -- --yes >/dev/null 2>"$work/destroy.log" ||
  { cat "$work/destroy.log"; echo "FAIL: destroy"; exit 1; }
# Empty when the namespace is gone; any other kubectl error stops the script.
ns_left=$(kubectl get namespace "$ns" --ignore-not-found -o name)
if [[ -n $ns_left ]]; then
  kubectl wait --for=delete "namespace/$ns" --timeout=120s >/dev/null
fi
echo "ok: destroyed; all revision checks passed"
