# Using nxube in CI

A CI pipeline for a release flake usually has two parts: checks that need no cluster, on
every change, and a deploy job with cluster access, on the main branch. The apps are made
for this: every one takes `--output json`, and all share one table of exit codes.

## Checks without a cluster

```console
$ nix flake check
```

This evaluates every release and renders it: types, required values, assertions, duplicate
resources and API availability for the target profile are all checked. Nothing contacts a
cluster, so it runs anywhere Nix runs.

YAML inputs (`importYAML`, `crd.fromYAML`) need import-from-derivation. If your CI runs
with `--no-allow-import-from-derivation`, convert CRDs with
`nix run github:Guno327/nxube#crd2nix` and values to `.nix` or `.json` files. Without YAML
inputs, `nix flake check --no-allow-import-from-derivation` passes.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | success / no changes |
| 1 | changes pending (`diff` only) |
| 2 | usage error |
| 3 | cannot reach or authenticate to the cluster |
| 4 | validation or apply failure (including immutable-field and field-manager conflicts) |
| 5 | readiness timeout or failed Job |
| 6 | lock held by another run |
| 7 | context mismatch |

The [apps reference](../reference/generated/apps.md) has the full usage text.

## JSON output

With `--output json`, standard output carries exactly one JSON document at the end of the
run (progress goes to standard error), also when the app fails:

```json
{
  "release": "api",
  "app": "diff",
  "outcome": "changes",
  "exitCode": 1,
  "resources": [
    { "group": "", "kind": "Secret", "namespace": "api", "name": "api", "phase": "main", "action": "change" },
    { "group": "apps", "kind": "Deployment", "namespace": "api", "name": "api", "phase": "main", "action": "change" }
  ]
}
```

`action` depends on the app:

| App | Actions |
|---|---|
| `diff` | `create`, `change`, `unchanged`, `recreate`, `prune`, `orphan` |
| `validate` | `valid`, `invalid`, `recreate`, `skipped` |
| `deploy` | `applied`, `recreated`, `pruned`, `orphaned` |
| `test` | `passed`, `failed` |
| `destroy` | `deleted`, `retained`, `failed` |

Entries can carry a `message`, for example the admission error of an `invalid` resource.

## A deploy job

This script validates a release against the cluster, shows the diff, and deploys only when
something changed. It keeps each step's JSON document as a report:

```bash
--8<-- "examples/ci/deploy.sh"
```

Notes on the choices it makes:

- **`validate` first.** It is a server-side dry run of every phase, so admission webhooks
  and ValidatingAdmissionPolicies judge the resources before anything changes. Resources
  whose CRD the release installs itself are reported as `skipped`, as are resources in a
  namespace that does not exist yet. `diff` reports those custom resources as `create`.
- **Changes needing `--recreate` stop the job.** Recreating deletes the resource first
  (for a StatefulSet, its pods), which deserves a person's decision.
- **Concurrent deploys.** A deploy holds a Lease (`default/nxube-lock.<namespace>.<release>`); a second
  deploy exits with code 6 instead of interleaving. A lock left by a killed job is reported
  as stale and removed only with `--force-unlock`.
- **Secrets.** Values referenced with `nxube.secretRef` are read when the apps run, so the
  CI system provides them as files or environment variables (see [Secrets](secrets.md)).

Run it with a kubeconfig for the target cluster:

```console
$ KUBECONFIG=$PWD/kubeconfig examples/ci/deploy.sh api
nxube: validate release `api' (namespace api, context k8s)
3 valid
nxube: diff release `api' (namespace api, context k8s)
change  Secret      api/api  (main)
change  Deployment  api/api  (main)
2 change, 1 unchanged
...
release `api' deployed
nxube: test release `api' (namespace api, context k8s)
release `api' has no test resources
```

The kubeconfig's context must be the release's (`profile.context`, `k8s` for the
`canonical-k8s` profile), or the apps exit with code 7. Pass `--context` to choose
another one explicitly.

## Building once, deploying elsewhere

When the deploy job's runner cannot run Nix or reach the internet, build the apps in an
earlier job and hand over their closure, as described in
[Air-gapped environments](air-gapped.md#deploying-without-network-access). The apps then
need only the API server.
