# Proposal

## Why

Helm's Go-template-over-YAML model gives untyped values, whitespace-sensitive templates, and renders that aren't reproducible. Changes also can't be reviewed as data before they reach the cluster. Nix already provides a typed module system, lazy evaluation, content-addressed builds and pinned inputs via flakes. A pure-Nix framework (working name **nxube**) can cover everything Helm is used for: parameterised, reusable, composable packages of Kubernetes resources. Standard `nix build` / `nix flake check` / `nix run` drive it, and Canonical Kubernetes (the `k8s` snap) is the primary target.

## What Changes

- New flake library (`nxube.lib`) that turns NixOS-style modules into a set of Kubernetes resources.
- Typed resource options **generated from the Kubernetes OpenAPI spec**, pinned to the Kubernetes minor version Canonical k8s ships. User-supplied CRD schemas are converted into the same typed options.
- A **package** abstraction that replaces Helm charts entirely (no Helm binary, no rendering of Helm charts):
  - typed, documented, defaulted values (replaces `values.yaml` + `values.schema.json`)
  - templating as ordinary Nix functions/modules (replaces Go templates, `_helpers.tpl`, library charts)
  - dependencies between packages, with value pass-through and conditional enablement (replaces `Chart.yaml` dependencies, `condition`/`tags`, subchart values, global values)
  - release identity (`name`, `namespace`) and package metadata (replaces `.Release`, `.Chart`)
  - a target cluster profile (k8s version, available API groups) instead of live `.Capabilities`/`lookup`
  - ordered deployment phases and test resources (replaces hooks and `helm test`)
  - post-deploy notes (replaces `NOTES.txt`)
  - supported Kubernetes version ranges per package (replaces `kubeVersion` in `Chart.yaml`)
  - optional release-owned namespaces (replaces `--create-namespace`)
  - release-wide labels, annotations and image rewrites, plus a config-checksum helper for rollouts
- **Rendering** through flake outputs: `nix build .#<release>` produces ordered, deterministic YAML manifests and an image inventory (all images and registry hosts, for proxy allowlisting or pre-pulling). `nix flake check` validates all releases with pure evaluation (no IFD on the common path) within a 2 s evaluation budget. A flake template (`nix flake init -t`) scaffolds new projects.
- **Deployment apps** through flake outputs: `nix run .#<release>.diff`, `.deploy` and `.destroy` use server-side apply, prune resources removed from the definition (ApplySet), wait for readiness, and run phases in order. Rollback means redeploying an earlier flake revision. No release history is kept in the cluster. The apps also provide a server-side dry-run `validate`, a per-release deploy lock, retention for resources that must survive prune and destroy (CRDs by default), guarded recreation for immutable-field changes, JSON output with stable exit codes for CI, and closures that deploy offline with only API-server access.
- A Canonical k8s integration: a default cluster profile, kubeconfig discovery (`k8s config` output / `KUBECONFIG`), and documented proxy (`NO_PROXY`) needs for air-gapped clusters.
- A **documentation site** in the repository, built on Read the Docs and with `nix build .#docs-site`. It has a capabilities page that always reports what the framework can do, tutorials, and generated reference pages. Examples in it are checked by `nix flake check`.
- Explicitly **out of scope**: consuming existing Helm charts, Helm-compatible release secrets/history, numbered `helm rollback`, and live-cluster `lookup` during evaluation.

## Capabilities

### New Capabilities
- `resource-schema`: Typed Kubernetes resource options generated from the OpenAPI spec and from user-supplied CRD schemas, plus evaluation-time validation.
- `packages`: The Helm-replacement package model: typed values, composition/dependencies, release identity, cluster profile, deployment phases, tests and notes.
- `manifest-rendering`: Turning an evaluated release into deterministic, ordered manifests, exposed as flake outputs and checks.
- `cluster-deployment`: Diff, validate, apply, prune, wait and destroy releases against a cluster (Canonical k8s first) via `nix run`, with locking, retention and CI-friendly output.
- `documentation`: A Read the Docs site with a maintained capabilities page, tutorials, and generated reference, with checked examples.

### Modified Capabilities
<!-- None: greenfield project with no existing specs. -->

## Impact

- New repository content: `flake.nix`, the `lib/` Nix library, a schema generator, deploy tooling, example packages, a flake template, tests, and the documentation site (`docs/`, `mkdocs.yml`, `.readthedocs.yaml`). The repository is currently empty apart from `CLAUDE.md`.
- New dependencies: `nixpkgs` (pinned), `kubectl` (for server-side apply/diff), MkDocs with the Material theme (docs, pinned both in nixpkgs and in `docs/requirements.txt` for Read the Docs) and the Kubernetes OpenAPI spec for the pinned version. The spec is fetched as a fixed-output derivation or vendored.
- Environment: this VM (Ubuntu 24.04, Canonical k8s 1.36, air-gapped through a Squid proxy) has no Nix yet, but it can host `/nix`, so Nix may be installed on it directly. A separate Nix-capable host that can reach the API server at `10.77.0.10:6443` is the fallback. Flake inputs and substituters must be reachable through the HTTPS proxy.
- Users: the authoring model changes from YAML + Go templates to Nix modules. No migration from existing Helm charts is provided.
