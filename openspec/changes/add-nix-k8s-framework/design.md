# Design

## Context

- The repository starts empty, apart from `CLAUDE.md`. Motivation and scope are in `proposal.md`, and the requirements are in `specs/`.
- The target cluster is Canonical Kubernetes (the `k8s` snap) on `kube` (`10.77.0.10:6443`), with Cilium as the CNI. The VM is air-gapped: outbound traffic is HTTPS-only through Squid at `10.77.0.1:3128`, and `NO_PROXY` covers the 10/8 range.
- `kube` runs Ubuntu 24.04 LTS with the `k8s` snap on the `1.36-classic/stable` track (v1.36.6). `sudo` is available. Determinate Nix 3.24.4 (Nix 2.35.6) is installed on `kube` in multi-user mode with flakes enabled. `/etc/nix/nix.conf` is managed by Determinate, so local settings go in `nix.custom.conf`. The `nix-daemon` service needs proxy environment variables to reach substituters (it does not read `/etc/environment`). A separate Nix-capable machine that can reach the API server is the fallback.
- Prior art reviewed: **kubenix** (module-system k8s resources with generated options, plus Helm support), **nixidy** (Argo CD-oriented generation), and **kubectl ApplySet** (alpha pruning mechanism).

## Goals / Non-Goals

**Goals:**
- Pure evaluation: no import-from-derivation (IFD) on the common path (typed resources, Nix values), so `nix flake check` is fast and works with `--no-allow-import-from-derivation`.
- Evaluation cost proportional to the resource kinds a release actually uses, not the whole Kubernetes API.
- Deploy tooling that is a thin, auditable wrapper around `kubectl`. It needs no custom controller. Nothing is installed in the cluster apart from the ApplySet parent Secrets and a short-lived lock Lease.
- Documentation that always matches the code: a Read the Docs site whose examples and reference are checked by `nix flake check`.

**Non-Goals:**
- A daemon or GitOps controller. Users can point Argo CD or Flux at `nix build` output themselves.
- Windows support, Intel macOS (`x86_64-darwin`, dropped by nixpkgs 26.11), and Nix versions without flakes.

## Decisions

### D1. Build our own library on `lib.evalModules`, not on kubenix
Releases, packages and resources are all NixOS-style modules evaluated with `lib.evalModules`. Resources live at `resources.<group-qualified plural>.<name>`, for example `resources.deployments.web` and `resources."certificates.cert-manager.io".tls`.
- *Alternatives:* Fork or extend kubenix. Its Helm integration and global option tree are exactly what we're dropping, and its large generated module slows evaluation. nixidy is tied to Argo CD.
- *Rationale:* We keep the proven ideas (generated options, module merging) while controlling the package/instance model and performance.

### D2. Pre-generated, committed per-version schema modules
A generator (a flake app run by maintainers) turns the upstream `swagger.json` for each supported Kubernetes minor into files under `schemas/k8s-<minor>/`: one trimmed schema per definition (`defs/<name>.json`), a kind index (`kinds.json`: group, version, kind, plural, scope, definition) and `meta.json`. Generated files are committed, so users never run the generator or IFD. They are stored as JSON data, not generated Nix code: `builtins.fromJSON (builtins.readFile …)` on a committed file is pure, and the same converter (`lib/schema.nix`) turns both these definitions and CRD schemas into option types, so there is one code path to test.
- Each kind becomes an `attrsOf (submodule …)` option without `freeformType`, so unknown fields error. Optional fields are `nullOr` with a `null` default and are stripped at render time.
- Laziness: a kind's submodule is only forced when the release defines something there. Kinds are registered through a lazily imported attrset, so unused kinds cost nothing.
- Recursive `$ref`s (such as `JSONSchemaProps`) are cut at a fixed depth and become an unchecked JSON type.
- `int-or-string`, `Quantity` and `x-kubernetes-preserve-unknown-fields` map to dedicated types.
- *Alternative:* Generate at evaluation time from JSON. This is possible in pure Nix, but it re-parses a multi-MB spec on every evaluation. Rejected for speed.

### D3. CRDs: pure path for Nix/JSON, opt-in IFD for YAML
`lib.crd.fromJSON`/`fromNix` convert `openAPIV3Schema` to option types in pure Nix, using the same converter as D2. Nix has no built-in YAML parser, so YAML CRDs, raw YAML manifests and YAML values files use `lib.importYAML`. It converts with `yq-go` in a derivation (IFD), and its documentation says so. A `nxube crd2nix` app vendors CRDs as Nix to avoid IFD entirely.
- *Alternative:* A YAML parser written in Nix. Rejected: fragile and slow.

### D4. Package = module; instance = submodule
A package is a module that declares `options.values` and sets `config.resources` from `config.values`, `release` (name, namespace, profile, global values) and `instance` (instance name). A release declares `instances.<name> = { package = …; values = …; namespace ? release namespace; }`. Each instance is evaluated as an isolated submodule, and its resources are lifted into the release's resource set.
- Dependencies are just nested `dependencies.<name>` instances inside a package, with `enable`. Their resources are lifted the same way, so disabled ones disappear.
- Global values are a release-level `global` option. Packages declare which keys they read, so typos still fail.
- Value overrides use normal module merging. `lib.mkForce` is the "force" priority, and files are imported as modules (Nix) or via D3 (YAML/JSON).
- The identity check (group, kind, namespace, name) happens after lifting. Duplicate definitions with equal content merge cleanly, and conflicting ones produce an error that names both instance paths.
- *Alternative:* Packages as plain functions `values -> resources`. Rejected: that loses typed defaults, documentation generation, `mkForce`, and error locations.

### D5. Rendering pipeline
Evaluation produces a sorted list of resources per phase as Nix values (`releases.<name>.rendered`). Nix attrsets are already key-sorted, so `builtins.toJSON` output is deterministic. A small derivation converts each phase's JSON to multi-document YAML with `yq-go` (pinned), then writes `<phase>.yaml`, `all.yaml` and `all.json`.
- Ordering: phase, then weight, then a fixed kind rank (CRD, Namespace, ServiceAccount/RBAC, ConfigMap/Secret/PVC, Service, workloads, Ingress/Gateway routes, other/custom resources), then namespace, then name.
- Flake outputs: `packages.<system>.<release>` (manifests), `checks.<system>.<release>` (same derivation plus assertion forcing), `apps.<system>."<release>-{diff,validate,deploy,test,destroy}"` and `legacyPackages.<system>.nxube.releases` for `nix eval`. The apps are also attributes of the rendered package, so `nix run .#<release>.deploy` works without quoting a dotted app name.

### D6. Deploy apps: shell around kubectl with one ApplySet per phase
`writeShellApplication` scripts with pinned `kubectl`, `yq-go`, `jq` and coreutils in their closure. For each phase, the deploy app:
1. resolves secret placeholders (D7) into a temporary file in a private tmpfs,
2. runs `kubectl apply --server-side --field-manager=nxube --applyset=secret/nxube-<release>-<phase> --prune`, with `KUBECTL_APPLYSET=true`,
3. waits with `kubectl wait`/`kubectl rollout status` (D6a).

The ApplySet parent Secret is stored in the release namespace. A separate ApplySet per phase keeps phase-by-phase application from pruning other phases.
- Diff: `kubectl diff --server-side` per phase for changes (exit 0/1), plus an ApplySet membership query compared with the rendered set to list pending prunes.
- Destroy: delete members of every ApplySet in reverse phase and kind order, then delete the parent Secrets.
- *Fallback:* ApplySet is still alpha in kubectl. If it proves unworkable for the pinned kubectl, switch to label-based inventory: the `nxube.dev/release` and `nxube.dev/phase` labels, with prune done by listing labelled resources and deleting those not in the rendered set. This doesn't change the specs.
- *Alternatives:* A Go/Rust deploy binary (more code to maintain), or Helm as the deploy engine (contradicts the pure-Nix decision).

**D6a. Readiness:** rollout status for Deployment/StatefulSet/DaemonSet, `condition=complete` for Jobs (with early exit on `condition=failed`), and `condition=Established` for CRDs. Every other kind counts as ready once applied. The default timeout is 5 minutes, overridable per release and per resource.

**D6b. Context guard:** the release option `cluster.context`. The apps compare it with `kubectl config current-context` and abort on a mismatch unless `--context` is given.

**D6c. Proxy warning:** the app parses the API server host from the kubeconfig. If `HTTPS_PROXY` is set and the host isn't matched by `NO_PROXY` (CIDR, suffix and exact matches), it warns.

### D7. Secrets via deploy-time placeholders
`lib.secretRef { file = "/run/secrets/db"; }` or `{ env = "DB_PASSWORD"; }` renders as the string `nxube-secret:v1:<base64 of the reference>`. The deploy app replaces placeholders with base64-encoded file or env contents in the private temp copy only, so the store never holds secret values. Literal Secret `data`/`stringData` triggers `lib.warn`.

### D8. Cluster profiles
`profiles.canonical-k8s` sets `kubernetesVersion`, `apiResources` (built-in group/versions plus those enabled by default k8s features: Cilium CRDs, Gateway API, the local-storage StorageClass) and the default context name. A user can extend it with `profiles.canonical-k8s // { apiResources = … ++ [ "cert-manager.io/v1" ]; }`. Schema version selection (D2) reads `kubernetesVersion` major.minor. A version without shipped schemas fails with a clear message.

### D9. Testing strategy
- Unit tests: `nix-unit` (or `lib.debug.runTests` checks) for type conversion, merging, ordering, placeholder encoding and error messages (expected-failure tests via `builtins.tryEval` and message matching).
- Golden tests: example packages rendered and compared byte-for-byte with committed YAML.
- Integration tests (manual or CI with cluster access): deploy, diff, prune, test and destroy against the `kube` Canonical k8s VM in a scratch namespace.

### D10. Release-wide transforms run after lifting
Common labels and annotations, image rewrites and the managed namespace are release options applied in one transform pass after instance resources are lifted and before ordering (D5), so they work for every package without package support.
- Labels go on `metadata.labels` and on pod template metadata (`spec.template.metadata`, `spec.jobTemplate.spec.template.metadata`) of built-in workloads. They never go into `selector`, because selectors are immutable and changing them would force recreation. Release-wide labels override package labels with the same key. Common annotations go on `metadata.annotations` only: on pod templates, every change would restart all pods.
- Image rewrites walk every pod spec of built-in workloads (`initContainers`, `containers`, `ephemeralContainers`); custom resources are left alone, because their `spec.template` need not be a pod template. Exact replacements (`images.replace."redis" = { newName; newTag; digest; }`) match the original image name, then the registry map (`images.registries."docker.io" = "registry.airgap"`) applies to the result, so a replacement's new image is mirrored too. Bare names are normalised to `docker.io/library/<name>` before matching. Images no rule matches keep their original spelling.
- **Image inventory** is computed from the transformed resources plus each package's `extraImages`. It is written as `images.txt` and `registries.txt` in the render output and exposed as `legacyPackages.<system>.nxube.releases.<r>.images` for `nix eval`.

### D11. Managed namespace outside the phase ApplySets
A namespace can't belong to an ApplySet whose parent Secret lives inside it. When `namespace.create = true`, the deploy app first runs a server-side apply on the Namespace (labelled `nxube.dev/release=<release>`), then the phases. Destroy deletes the namespace last, and only if its label names this release. When `namespace.create = false`, the preamble checks that the namespace exists and fails otherwise.

### D12. Package metadata for version constraints and checksums
`package.kubernetesVersions = { min = "1.30"; max = "1.36"; }` (both optional, inclusive; set next to `package.name`, since a module cannot have a top-level `meta`) is checked against the profile's major.minor with `lib.versionAtLeast`. `lib.configChecksum [ cfgMap secret ]` returns `{ "nxube.dev/config-checksum" = sha256 of builtins.toJSON of the data; }` for pod template annotations. Secret data holds placeholders (D7), so only reference changes are detected. A deploy-time value change does not trigger a rollout, and the docs say so.

### D13. Deploy lock as a coordination.k8s.io Lease
The apps create Lease `nxube-lock-<namespace>-<release>` in namespace `default` (always there, so the lock does not move when an owned namespace is created) with `holderIdentity = <user>@<host>:<pid>`, `leaseDurationSeconds = 60`. `kubectl create` is atomic: if the Lease exists, the lock is held. A background loop renews `renewTime` every 20 s and the Lease is deleted on exit (trap). A Lease whose `renewTime + leaseDurationSeconds` is in the past is stale, and `--force-unlock` deletes it before acquiring. `diff` and `validate` take no lock.

### D14. Retention via annotation and ApplySet exclusion
`nxube.dev/retain: "true"` marks a resource as retained. It is set with the helper `nxube.retain` (merged into a resource like `nxube.phase`, since resources are typed by the Kubernetes schemas and take no extra options) and defaults to on for CRDs (`release.retainCRDs = true`; a CRD can opt out with the annotation set to `"false"`). Destroy also leaves an owned namespace in place when retained resources live in it. Before pruning, the deploy app compares ApplySet members with the rendered set. Retained members that are no longer rendered have their `applyset.kubernetes.io/part-of` label removed, so kubectl's prune skips them, and they are reported as orphaned. Destroy skips members that carry the annotation. With the label-inventory fallback (D6), the same annotation is checked before deleting.

### D15. Immutable changes detected through server-side dry run
Before each phase, deploy runs `kubectl apply --server-side --dry-run=server`. A 422 response whose cause says `field is immutable` (or the Job `spec.template` equivalent) is reported with resource and field paths, and the phase is not applied. `diff` reports such resources as `recreate`. With `--recreate`, deploy deletes the affected resources (`--cascade=foreground`, waiting for deletion), then applies the phase normally. The same dry run backs the `validate` app (D16).

### D16. Validate app, output format and exit codes
`validate` runs the D15 server-side dry run for every phase. Custom resources whose CRD is in the release but not yet served are reported as `skipped`. Every app accepts `--output text|json`. JSON mode prints one document at the end: `{ release, app, outcome, exitCode, resources: [ { group, kind, namespace, name, phase, action, message? } ] }`, built with `jq` from per-resource results gathered during the run. Exit codes are shared by all apps and documented in the generated reference:

| Code | Meaning |
|---|---|
| 0 | success / no changes |
| 1 | changes pending (diff only) |
| 2 | usage error |
| 3 | cannot reach or authenticate to the cluster |
| 4 | validation or apply failure (including immutable-field conflict, field-manager conflict) |
| 5 | readiness timeout or failed Job |
| 6 | lock held by another run |
| 7 | context mismatch |

### D17. Offline closures
The apps are `writeShellApplication` scripts whose `runtimeInputs` (kubectl, jq, yq-go, coreutils, util-linux) and rendered manifest store paths are referenced directly, so the closure is complete and the scripts never call `nix`. A check builds each app and asserts that its script contains no `nix ` invocation or `/nix/var` access. The deploying tutorial documents `nix copy --to ssh://host` and `nix bundle --bundler github:NixOS/bundlers#toArx`.

### D18. Flake template
The nxube flake exposes `templates.default` (directory `template/`): a `flake.nix` using `nxube.lib.mkFlake`, one package (a small web app) and one release targeting `profiles.canonical-k8s`. A check copies the template into a temporary directory, points its input at the current source and runs evaluation and rendering, so the template never goes stale.

### D19. Documentation site: MkDocs Material on Read the Docs
- **Tool:** MkDocs with the Material theme. It uses Markdown (like the rest of the repo), has a strict mode (`mkdocs build --strict`) and is supported by Read the Docs. `pymdownx.snippets` includes code straight from repository files, so tutorials show the real, checked example files.
- **Layout:** `mkdocs.yml` and `.readthedocs.yaml` at the root, pages under `docs/`: `index.md`, `capabilities.md`, `tutorials/` (getting started, packages, dependencies, CRDs, secrets, Canonical k8s, air-gapped, CI), `reference/` (generated) and `contributing/` (the current `development.md` moves here).
- **Builds:** `packages.<system>.docs-site` builds with mkdocs-material from pinned nixpkgs. Read the Docs installs pinned versions from `docs/requirements.txt`. A check compares the two version sets and fails on drift (a warning in check output goes unnoticed).
- **Generated reference:** `nix run .#generate-docs` writes `docs/reference/generated/*.md` from `nixosOptionsDoc` (release and package options), from doc comments on `nxube.lib` functions, from app usage text with the exit code table, and from the values of example packages. The output is committed, and `checks.docs-reference` regenerates it and fails on any difference.
- **Capabilities page:** `checks.docs-capabilities` lists the directories under `openspec/specs/` (and the specs of open changes, once archived) and fails if a capability has no `## <name>` heading on `capabilities.md`. Each entry has `Status:` (planned, experimental or stable), "Works today" and "Limitations". The page is part of every change's tasks.
- **Checked examples:** tutorial code lives in `examples/` and `templates/`, which the flake checks evaluate. Pages include it with snippets and never copy code into the page.
- *Alternatives:* Sphinx with MyST (heavier, reStructuredText habits), mdBook (no Read the Docs support).

## Risks / Trade-offs

- [Evaluation time with large generated schemas] → Lazy per-kind modules (D2). Benchmark early with a release using about 30 kinds and keep a budget of under 2 s evaluation.
- [kubectl ApplySet is alpha and may change] → Pin kubectl, and keep the label-inventory fallback (D6) behind one internal interface.
- [YAML inputs need IFD] → Document it, provide `crd2nix`, and keep all core paths IFD-free.
- [Nix not yet on the target VM] → Install Nix on `kube` through the proxy (task 1.1). If that fails, deploy apps only need a kubeconfig and network access to `10.77.0.10:6443`, so run them from a Nix-capable host, or `nix bundle`/copy the closure to a machine that can reach the API.
- [Fetching inputs through Squid] → Flake inputs (GitHub tarballs) and `cache.nixos.org` use HTTPS on port 443, so they work through the CONNECT-only proxy. If Squid enforces a domain allowlist, `github.com`, `codeload.github.com` and `cache.nixos.org` need allowing; report this rather than working around it.
- [Recursive/huge CRD schemas, e.g. Cilium] → Depth cutoff to an unchecked type (D2). Users can opt out per kind.
- [Lease lock depends on clocks and a renewal loop] → Staleness uses the API server's `renewTime` compared with local time, so large clock skew can make a live lock look stale. `--force-unlock` is always explicit and never automatic.
- [Retention leaves orphans] → Retained resources removed from a definition are reported every time as orphaned, and the docs explain how to delete them by hand.
- [Docs drift from code] → Generated reference with a staleness check, snippets from checked files, and the capabilities check (D19).
- [Read the Docs builds without Nix] → Generated pages are committed, and MkDocs versions are pinned in both places with a drift check.
- [No in-cluster release history] → An accepted trade-off. Rollback is tied to VCS revisions, which must be kept and reachable.

## Migration Plan

Greenfield, so nothing is migrated. Rollout order: docs skeleton → schemas and core evaluation → packages → rendering and checks → deploy apps → Canonical k8s profile and integration test. The capabilities page is updated as each capability lands. Each step works on its own: render-only use is fine before the deploy apps exist.

## Open Questions

- ~~Exact Kubernetes minor of the installed Canonical k8s track.~~ Resolved: the snap tracks `1.36-classic/stable` (v1.36.6), so ship schemas for 1.36 and 1.35. Confirm the server version with `sudo k8s kubectl version` once the cluster is bootstrapped.
- Where Nix will run for development and CI: directly on `kube` (preferred, now that it runs standard Ubuntu), or a separate host or VM as a fallback.
- Final project/flake name (`nxube` is the working name).
