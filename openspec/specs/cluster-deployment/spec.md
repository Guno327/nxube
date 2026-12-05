# cluster-deployment Specification

## Purpose
Applies, diffs, prunes, tests and removes rendered releases on a live cluster through `nix run` apps. Canonical Kubernetes is the primary target, and the cluster's live state is the only state.

## Requirements

### Requirement: Deployment apps per release
For each release the flake SHALL expose `nix run` apps for `diff`, `validate`, `deploy`, `test`, and `destroy`. They SHALL operate on that release's pinned rendered manifests.

#### Scenario: Apps are listed
- **WHEN** a user runs `nix flake show` on a flake with release `web`
- **THEN** apps for diffing, validating, deploying, testing, and destroying `web` are listed

### Requirement: Cluster connection
Deployment apps SHALL connect using `KUBECONFIG` or an explicit `--kubeconfig`/`--context` argument. A release MAY declare a default context. Apps SHALL refuse to run if the current context differs from the release's declared one, unless `--context` is given explicitly.

#### Scenario: Context mismatch protection
- **WHEN** a release declares context `prod` and the current kubeconfig context is `dev`
- **THEN** the deploy app exits non-zero without changing anything and reports both context names

### Requirement: Diff before apply
The diff app SHALL show, against live state, which resources would be created, changed (with a field-level diff), and pruned. It SHALL exit 0 when there are no changes and 1 when there are changes.

#### Scenario: No changes
- **WHEN** a deployed release is diffed with an unchanged definition
- **THEN** the app reports no changes and exits 0

#### Scenario: Pending prune shown
- **WHEN** a resource has been removed from the definition since the last deploy
- **THEN** the diff lists it as to be pruned

### Requirement: Server-side apply
The deploy app SHALL apply resources with Kubernetes server-side apply under a stable field manager name, and SHALL apply phases in order.

#### Scenario: Field ownership
- **WHEN** another controller owns a field that the release does not set
- **THEN** deploy leaves that field unchanged

#### Scenario: Field conflict
- **WHEN** another field manager owns a field that the release sets
- **THEN** deploy fails and reports the conflict, unless `--force-conflicts` is passed

### Requirement: Pruning removed resources
The deploy app SHALL track the release's resources in the cluster (for example as a Kubernetes ApplySet) and SHALL delete resources that belonged to the release but are no longer defined, except retained resources (see Resource retention). Resources not owned by the release SHALL never be pruned.

#### Scenario: Resource removed from definition
- **WHEN** a ConfigMap is removed from the release and deploy runs
- **THEN** the ConfigMap is deleted from the cluster

#### Scenario: Unrelated resource untouched
- **WHEN** a resource with the same kind and namespace exists but was not created by the release
- **THEN** deploy does not delete it

### Requirement: Waiting for readiness
After each phase, the deploy app SHALL wait until the phase's resources report ready (Deployments/StatefulSets/DaemonSets rolled out, Jobs complete, CRDs established) or a configurable timeout passes. It SHALL fail on timeout or on a failed Job.

#### Scenario: Pre-deploy job fails
- **WHEN** a `pre-deploy` Job fails
- **THEN** deploy stops before applying `main`, exits non-zero, and shows the Job's failure status

#### Scenario: CRD established before custom resources
- **WHEN** a phase includes a new CRD and custom resources of that kind
- **THEN** the custom resources are applied only after the CRD reports Established

### Requirement: Rollback through revisions
The framework SHALL NOT keep release history in the cluster. Rolling back SHALL be done by deploying an earlier flake revision, for example `nix run github:org/repo/<rev>#web.deploy`. That deploy SHALL prune back to exactly that revision's resources, except retained resources, which are left in place and reported.

#### Scenario: Deploy an older revision
- **WHEN** a user deploys an older flake revision that lacks a resource the current revision added
- **THEN** that resource is pruned and the cluster matches the older revision

### Requirement: Destroy
The destroy app SHALL run the `pre-destroy` phase, delete every resource the release owns in reverse apply order except retained resources, then run the `post-destroy` phase. It SHALL ask for confirmation unless `--yes` is passed.

#### Scenario: Confirmed destroy
- **WHEN** a user runs the destroy app with `--yes`
- **THEN** every non-retained resource owned by the release is deleted, and resources not owned by it remain

### Requirement: Canonical Kubernetes support
The framework SHALL ship a default cluster profile matching Canonical k8s (its Kubernetes version and bundled components, such as the Cilium CNI and the built-in ingress, gateway, DNS and local-storage features). It SHALL document getting a kubeconfig with `k8s config`.

#### Scenario: Deploying to Canonical k8s
- **WHEN** a release using the Canonical k8s profile is deployed with a kubeconfig from `sudo k8s config`
- **THEN** the release is applied and becomes ready on the cluster

### Requirement: Proxy-aware operation
Deployment apps SHALL honour `HTTPS_PROXY`/`NO_PROXY`. When the API server address would be routed through a configured proxy, they SHALL show a warning naming the address.

#### Scenario: API server not in NO_PROXY
- **WHEN** `HTTPS_PROXY` is set and the API server host is not matched by `NO_PROXY`
- **THEN** the app warns that requests to the API server will go through the proxy

### Requirement: Server-side validation
For each release the flake SHALL expose a `validate` app that sends the rendered manifests to the API server as a server-side dry run, so that API validation and admission webhooks check them without changing the cluster. Custom resources whose CRD is part of the same release and not yet installed SHALL be reported as skipped, not as failures.

#### Scenario: Admission rejection found before deploy
- **WHEN** an admission policy on the cluster would reject one of the release's resources
- **THEN** the validate app exits non-zero, names the resource and shows the rejection message, and the cluster is unchanged

### Requirement: Deploy locking
Only one deploy, test or destroy of a given release SHALL run against a cluster at a time. A second run SHALL fail without changing anything while the first holds the lock. A lock whose holder stopped renewing it SHALL count as stale and SHALL be removable by an explicit unlock option.

#### Scenario: Concurrent deploy refused
- **WHEN** a deploy of release `web` is running and a second deploy of `web` starts against the same cluster
- **THEN** the second deploy exits non-zero without changing anything and reports who holds the lock and since when

#### Scenario: Stale lock
- **WHEN** a deploy was killed while holding the lock and the lock's lease has expired
- **THEN** a new deploy reports the stale lock and proceeds only when the explicit unlock option is given

### Requirement: Resource retention
A resource SHALL be markable as retained. Retained resources SHALL NOT be pruned when removed from the definition, nor deleted by destroy. They SHALL be reported as left in place. CustomResourceDefinitions SHALL be retained by default, and a release SHALL be able to turn that default off.

#### Scenario: Retained volume survives destroy
- **WHEN** a release with a retained PersistentVolumeClaim is destroyed
- **THEN** every other release-owned resource is deleted, the PersistentVolumeClaim remains, and destroy lists it as retained

#### Scenario: Retained resource removed from definition
- **WHEN** a retained resource is removed from the release and deploy runs
- **THEN** the resource stays in the cluster, is no longer tracked as part of the release, and deploy reports it as orphaned

### Requirement: Immutable field changes
When a change would modify an immutable field (such as a Deployment selector or a Job template), diff SHALL report that the resource needs recreating, and deploy SHALL fail before applying that phase and name the resource and field. Deploy SHALL delete and recreate such resources only when an explicit recreate option is given.

#### Scenario: Selector change without recreate
- **WHEN** a Deployment's selector is changed and deploy runs without the recreate option
- **THEN** deploy exits non-zero before applying the phase and names the Deployment and the immutable field

#### Scenario: Recreate requested
- **WHEN** the same deploy runs with the recreate option
- **THEN** the Deployment is deleted, applied again with the new selector, and awaited for readiness

### Requirement: Machine-readable output and exit codes
Every deployment app SHALL support a JSON output mode that reports per-resource results (created, changed, unchanged, pruned, retained, skipped, failed) and the overall outcome. Every app SHALL use documented, stable exit codes that tell success, pending changes, usage errors, cluster connection errors, validation or apply failures, readiness timeouts, a held lock and context mismatch apart.

#### Scenario: Diff in CI
- **WHEN** a CI job runs the diff app in JSON mode on a release with one changed and one pruned resource
- **THEN** the output is a single JSON document that lists both resources with their actions, and the exit code is the documented "changes pending" code

### Requirement: Offline deploy closure
Deployment apps SHALL NOT evaluate Nix or fetch anything at run time. Their closure SHALL contain the rendered manifests and every tool they run, so that a copy of the closure (for example via `nix copy` or `nix bundle`) works on a machine whose only network access is to the API server.

#### Scenario: Deploying from a copied closure
- **WHEN** a deploy app's closure is copied to a machine with no internet access and no flake source, and that machine can reach the API server
- **THEN** the app deploys the release successfully
