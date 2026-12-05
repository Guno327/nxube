# Tasks

## 1. Environment and scaffolding

- [x] 1.1 Set up a Nix-capable environment (flakes enabled) with HTTPS access through the proxy and network access to `10.77.0.10:6443`. Record the choice in `docs/development.md`, and verify that `nix flake metadata github:NixOS/nixpkgs/nixos-unstable` succeeds there
- [x] 1.2 On `kube`, record the Canonical k8s Kubernetes version (`sudo k8s kubectl version`) and enabled features (`sudo k8s status`) in `docs/development.md`, and verify that a kubeconfig from `sudo k8s config` works with `kubectl get nodes` from the Nix environment
- [x] 1.3 Create `flake.nix` (pinned nixpkgs; systems x86_64-linux, aarch64-linux and aarch64-darwin, since nixpkgs 26.11 dropped x86_64-darwin), `lib/default.nix` and a `tests/` layout wired into `checks`. Verify that `nix flake check` passes on the empty skeleton
- [x] 1.4 Add `nix-unit` (or a `runTests`-based check harness) with one trivial passing test and one expected-failure test, and verify both are reported by `nix flake check`
- [x] 1.5 Create the docs skeleton: `mkdocs.yml` (Material theme, strict mode, snippets), `.readthedocs.yaml`, `docs/requirements.txt`, `docs/index.md`, `docs/capabilities.md` listing all five capabilities as `planned`, and move `docs/development.md` to `docs/contributing/development.md`. Add `packages.docs-site` and `checks.docs-capabilities`. Verify that `nix build .#docs-site` passes, that it fails on a deliberately broken link, and that the capabilities check fails when a heading is removed

## 2. Schema generation (resource-schema)

- [x] 2.1 Write the OpenAPI → Nix type converter in pure Nix (objects, arrays, maps, enums, `int-or-string`, `Quantity`, `preserve-unknown-fields`, recursion depth cutoff), with unit tests for each JSON-schema construct passing
- [x] 2.2 Write the maintainer generator app (`nix run .#generate-schemas -- <minor>`) that fetches `swagger.json` as a fixed-output derivation and emits per-kind files under `schemas/k8s-<minor>/`. Verify that rerunning it gives no git diff
- [x] 2.3 Generate and commit schemas for the Kubernetes minor from 1.2 and the one before it, and verify that a sample of kinds (Deployment, Service, ClusterRole, CronJob, Ingress) evaluates
- [x] 2.4 Build the lazy kind registry and `resources.<plural>.<name>` options, with namespace inheritance and cluster-scoped namespace stripping. Verify with unit tests for the typed-field, wrong-type, unknown-field, namespace-inheritance and cluster-scoped scenarios
- [x] 2.5 Make the release's cluster-profile version select the schema, with an `apiVersion`-not-served error and an error for unsupported versions, and verify with expected-failure tests
- [x] 2.6 Add `lib.crd.fromJSON`/`fromNix`, an untyped-CRD escape hatch, and `lib.importYAML` (IFD, documented). Verify with tests that use a sample cert-manager CRD (valid custom resource, invalid field, untyped)
- [x] 2.7 Add a `crd2nix` app, and verify it converts the sample CRD YAML into a Nix file that evaluates without IFD (`nix flake check --no-allow-import-from-derivation`)
- [x] 2.8 Add raw manifest input (attrset and multi-document YAML) validated against the schemas, plus the duplicate-identity check that names both locations. Verify with tests
- [x] 2.9 Add a benchmark release with about 30 kinds and a `nix run .#bench` app, and verify it stays under the 2 s budget on `kube`. Add a test that a ConfigMap-only release forces no other kind's schema module. Record the result in `docs/contributing/development.md`
- [x] 2.10 Write the `tutorials/crds.md` page and a resources page (typed resources, raw manifests, IFD caveats), with code included from checked files under `examples/`. Mark `resource-schema` as `experimental` on the capabilities page with its limitations, and verify `nix build .#docs-site`

## 3. Packages

- [x] 3.1 Implement the package module interface (metadata, `options.values`, `config.resources`, `release`/`instance` args) and the release `instances.<name>` submodule that lifts resources. Verify with tests for default and missing required values
- [x] 3.2 Add layered value overrides from Nix files, inline attrsets and YAML/JSON (via `importYAML`), with `mkForce`. Verify with tests for the environment override and YAML values scenarios
- [x] 3.3 Add nested `dependencies.<name>` with `enable`, parent value pass-through and the release-level `global` values. Verify with tests for the disabled-dependency, parent-sets-values and shared-values scenarios
- [x] 3.4 Support multiple instances with name derivation, plus standard `app.kubernetes.io/*` labels. Verify with tests for the two-instances and standard-labels scenarios
- [x] 3.5 Add cluster profiles, including `profiles.canonical-k8s` built from 1.2, with API-availability helpers. Verify with tests for the conditional ServiceMonitor scenario and an evaluation test with no network
- [x] 3.6 Add phases and weights, package assertions, test-phase resources and the notes option. Verify with unit tests for phase assignment and assertion failure messages
- [x] 3.7 Add `lib.secretRef` placeholder encoding and the literal-Secret warning. Verify with tests that rendered output holds only placeholders and that the warning is emitted
- [x] 3.8 Add a docs output that generates the values reference for a package, and verify that `nix build .#docs.<package>` lists every value with its type, default and description
- [x] 3.9 Write the example packages `examples/web-app` (Deployment, Service, optional Ingress, HPA) and `examples/redis` (StatefulSet, PVC), with web-app depending on redis. Write `tutorials/packages.md` and `tutorials/dependencies.md` with code included from the examples, and verify the examples evaluate in checks and the site builds
- [x] 3.10 Add `package.kubernetesVersions` (`min`/`max`) checked against the profile. Verify with an expected-failure test whose message names the package, range and profile version
- [x] 3.11 Add the release `namespace` options (`create`, `labels`, `annotations`) and render the Namespace separately from the phases. Verify with unit tests that the Namespace is not in any phase output
- [x] 3.12 Add the release-wide transform pass: `commonLabels`, `commonAnnotations`, registry map and image replacements (with normalisation of bare names). Verify with tests for the common-label (selectors unchanged) and registry-mirror scenarios, across Deployment, StatefulSet, DaemonSet, Job and CronJob
- [x] 3.13 Add `lib.configChecksum`, and verify with tests that a ConfigMap content change only changes the pod-template annotation, and that a secret reference (not its value) feeds the hash. Mark `packages` on the capabilities page

## 4. Rendering and flake interface (manifest-rendering)

- [x] 4.1 Implement deterministic ordering (phase, weight, kind rank, namespace, name) and null stripping, with unit tests for CRD-before-custom-resource and weight-override ordering passing
- [x] 4.2 Implement the JSON → YAML render derivation (`<phase>.yaml`, `all.yaml`, `all.json`) with a pinned `yq-go`. Verify that `nix build .#<example>` output parses with `kubectl apply --dry-run=client -f`
- [x] 4.3 Implement `nxube.lib.mkFlake`/`mkReleases` producing `packages`, `checks`, `apps` and `legacyPackages` for every system. Verify that `nix flake show` on `examples/flake` lists the expected outputs
- [x] 4.4 Add golden tests that compare example renders byte-for-byte with committed YAML, and verify that `nix build --rebuild` reproduces identical output
- [x] 4.5 Make errors name the release, package, option path and definition file. Verify with expected-failure tests that match on `values/prod.nix` in the message, and check that `nix flake check` fails on an invalid release
- [x] 4.6 Write `tutorials/getting-started.md` (template, `nix build`, `nix eval`, `nix flake check`), and verify its commands run as written in a fresh directory
- [x] 4.7 Add the image inventory (`images.txt`, `registries.txt` in the render output, plus the `images` attribute for `nix eval`) including package `extraImages`. Verify with tests for the listing and registry-mirror scenarios
- [x] 4.8 Make YAML inputs fail clearly when IFD is disallowed, naming the file and the `crd2nix`/Nix alternative. Verify with an expected-failure test under `--no-allow-import-from-derivation`
- [x] 4.9 Add `templates.default` and a check that instantiates it against the current source. Verify that `nix flake init -t` in an empty directory followed by `nix flake check` passes. Mark `manifest-rendering` on the capabilities page

## 5. Deployment apps (cluster-deployment)

- [x] 5.1 Implement the shared app preamble: kubeconfig/`--context` handling, the release context guard, and the `NO_PROXY` matcher warning. Verify with shell tests (bats or a Nix `runCommand`) for the mismatch and proxy-warning scenarios
- [x] 5.2 Implement deploy-time secret placeholder resolution into a private temp dir (file and env sources), and verify with a test that output holds resolved values while the store path holds none
- [x] 5.3 Implement `deploy`: phase-ordered server-side apply with `--field-manager=nxube`, one ApplySet per phase, conflict reporting and `--force-conflicts`. Verify on the `kube` cluster in a scratch namespace
- [x] 5.4 Implement readiness waiting (rollouts, Job complete/failed, CRD Established) with a configurable timeout. Verify on `kube` that a failing `pre-deploy` Job stops the deploy before `main`
- [x] 5.5 Implement `diff` with changes plus a list of pending prunes, exiting 0 or 1. Verify on `kube` for the no-change and removed-resource scenarios
- [x] 5.6 Implement pruning, and verify on `kube` that a removed ConfigMap is deleted while an unrelated ConfigMap in the same namespace survives
- [x] 5.7 Implement `test` (apply the test phase, await, report, clean up) and print notes after deploy. Verify on `kube` with the web-app example's test Job
- [x] 5.8 Implement `destroy` (pre-destroy, reverse-order delete of ApplySet members, post-destroy, `--yes` confirmation). Verify on `kube` that only release-owned resources are removed
- [x] 5.9 If ApplySet proves unworkable with the pinned kubectl, switch to the label-based inventory behind the same interface, and verify that 5.5–5.8 still pass (skip this task if ApplySet works). Not needed: ApplySet works with the pinned kubectl 1.37.2 against Kubernetes 1.36 (verified in 5.3–5.8)
- [x] 5.10 Write `tutorials/canonical-k8s.md` (kubeconfig via `k8s config`, the proxy/`NO_PROXY` note, rollback by deploying an older flake revision), and verify the documented commands work against `kube`
- [x] 5.11 Implement the Lease-based deploy lock with renewal, cleanup on exit and `--force-unlock`. Verify on `kube` that a second concurrent deploy exits with code 6, and that a killed deploy's lock is reported stale and removed only with `--force-unlock`
- [x] 5.12 Implement managed-namespace creation before phases and deletion last on destroy (only when labelled with the release), plus the missing-namespace preflight. Verify on `kube` for both namespace scenarios
- [x] 5.13 Implement retention (`retain` option, CRDs retained by default, ApplySet label removal for orphans, destroy skipping). Verify on `kube` that a retained PVC survives destroy and that a retained ConfigMap removed from the definition is left and reported as orphaned
- [x] 5.14 Implement immutable-change detection with the server-side dry run, the `recreate` action in diff and `--recreate` in deploy. Verify on `kube` with a Deployment selector change, with and without `--recreate`
- [x] 5.15 Implement the `validate` app (server-side dry run per phase, CRD-pending resources reported as skipped). Verify on `kube` with a ValidatingAdmissionPolicy that rejects a test resource
- [x] 5.16 Implement `--output json` and the shared exit code table for all apps. Verify with tests that diff JSON lists changed and pruned resources and that each documented exit code can be produced
- [x] 5.17 Add the offline-closure check (no `nix` invocation in app scripts). Verify on `kube` by deploying from a closure copied with `nix copy` into a separate store, with no flake source and no proxy variables set. Mark `cluster-deployment` on the capabilities page

## 6. Documentation

- [x] 6.1 Implement `nix run .#generate-docs` (release/package options via `nixosOptionsDoc`, `nxube.lib` function docs, app usage and exit codes, example package values) writing `docs/reference/generated/`, plus `checks.docs-reference`. Verify that changing an option description without regenerating fails the check
- [x] 6.2 Write the remaining tutorials: `secrets.md`, `air-gapped.md` (image inventory, registry allowlisting, offline closures) and `ci.md` (JSON output, exit codes, `validate`), with code included from checked files. Verify that `nix build .#docs-site` passes
- [x] 6.3 Add the MkDocs version-drift check between nixpkgs and `docs/requirements.txt`, and verify a Read the Docs-equivalent build (`pip install -r docs/requirements.txt && mkdocs build --strict` in a clean venv) produces the same page list as `nix build .#docs-site`
- [x] 6.4 Add `checks.docs-examples`, which evaluates every file that docs pages include through snippets. Verify that breaking one tutorial example fails `nix flake check` and names the file, and that the check fails if a page includes a file outside `examples/` or `templates/`. The template directory is `template/`, so that is the allowed prefix
- [x] 6.5 Review `docs/capabilities.md` against the implemented behaviour, and set each capability's status and limitations

## 7. End-to-end verification

- [ ] 7.1 On `kube`, deploy the web-app + redis example from a flake revision, change values and redeploy, then deploy the previous revision. Verify that the cluster matches each revision (including pruning) and that `diff` exits 0 after each deploy
- [ ] 7.2 Verify that `nix flake check --no-allow-import-from-derivation` passes on the repository, excluding the documented YAML-input tests
- [ ] 7.3 Follow `tutorials/getting-started.md` and `tutorials/canonical-k8s.md` word for word on `kube`, and fix any step that does not work as written
