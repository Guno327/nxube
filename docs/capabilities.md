# Capabilities

What nxube can do today. Every capability in the project's specifications has an entry
here. A change that adds, removes or alters a capability updates this page in the pull
request to `main` that implements the change; a change with no code (such as a spec-only
change) updates it in a normal pull request of its own, since a sync pull request changes
only `openspec/`. A new capability's entry, as **planned**, is on `main` before its spec
(or a change's spec delta that adds it) is synced there. A removed capability's entry
stays, its summary saying that it is being removed, until its spec is removed from `main`;
it is then deleted in a normal pull request opened once that removal is on `main`.
`nix flake check` fails if a capability, including one in an open change's spec delta,
is missing; it does not fail on an entry whose spec is gone.

Statuses: **planned** (specified, not implemented), **experimental** (implemented, may
change), **stable**.

## resource-schema

**Status:** experimental

Typed Kubernetes resource options generated from the OpenAPI spec (Kubernetes 1.36 and
1.35) and from CRD schemas, with evaluation-time validation and raw manifest input.
See [Resources](resources.md) and [Custom resources](tutorials/crds.md).

- **Works today:**
    - typed `resources.<plural>.<name>` for every creatable built-in kind, with
      identity defaults, namespace inheritance and cluster-scoped namespace stripping
    - per-`apiVersion` schemas, and schema selection from the release's cluster profile
    - CRDs from Nix, JSON or YAML, untyped kinds, and the `crd2nix` app
    - raw manifests (attrsets, `List` objects, YAML) validated like typed resources
    - duplicate detection that names every location
    - evaluation of a 31-kind release in about 0.5 s
- **Limitations:**
    - list fields are plain lists: two modules setting the same container list conflict
      instead of merging by key (`x-kubernetes-list-map-keys` is not used yet)
    - `pattern`, `minimum`/`maximum`, formats and CEL validations are not checked;
      `enum` is checked where a schema declares it, which in practice means CRDs (the
      Kubernetes OpenAPI v2 spec only describes allowed values in prose)
    - recursive schemas (such as `JSONSchemaProps` inside CRDs) are unchecked below the
      first repetition
    - YAML input needs import-from-derivation

## packages

**Status:** experimental

The Helm-replacement package model: typed values, overrides, dependencies, multiple
instances, cluster profiles, phases, tests, notes, deploy-time secrets, namespaces,
release-wide labels and image rewrites.

- **Works today:**
    - Packages as modules with typed values, defaults and required values; errors name the
      release, instance, package and value ([tutorial](tutorials/packages.md)).
    - Values layered from attrsets, functions, `.nix`, `.json` and (with IFD) YAML files,
      merged with module priorities.
    - Nested dependencies with `enable`, value pass-through and release-wide `global` values
      ([tutorial](tutorials/dependencies.md)).
    - Several instances of a package; standard `app.kubernetes.io/*` labels.
    - Cluster profiles: `release.hasApi`, `release.hasKind`, `profile.features`,
      `profile.extraApiResources`.
    - Phases and weights (`nxube.phase`), `assertions`, `warnings`, `notes`.
    - `nxube.secretRef` placeholders and the literal-Secret warning.
    - Generated values reference (`nxube.valuesDoc`, `nix build .#docs.<package>`).
    - Deploy-time secret references resolved by the deploy apps
      ([tutorial](tutorials/secrets.md)).
    - Kubernetes version ranges (`package.kubernetesVersions`).
    - Owned namespaces (`namespace.create`, labels, annotations), rendered apart from the
      phases.
    - Release-wide `commonLabels`, `commonAnnotations`, registry rewrites and image
      replacements, for built-in workloads.
    - `nxube.configChecksum` for rolling pods on ConfigMap and Secret changes.
- **Limitations:**
    - Release-wide labels and image rewrites skip custom resources.
    - `configChecksum` sees secret references, not deploy-time values: a new value behind
      the same reference does not roll the pods.
    - Secret references must be printable ASCII (file paths and variable names).

## manifest-rendering

**Status:** experimental

Deterministic, ordered manifests and image inventories through `nix build`, pure
`nix flake check` validation, `nix eval` access and a flake template.

- **Works today:**
    - `nxube.lib.mkFlake { nixpkgs; releases; packages; }`: `packages.<system>.<release>`,
      `checks.<system>.<release>`, the deploy apps, `legacyPackages.<system>.nxube.releases`
      and `docs`.
    - `nix build .#<release>`: `<phase>.yaml` for every phase, `namespace.yaml`,
      `all.yaml`, `all.json` (a `List`), `images.txt`, `registries.txt`, `NOTES.txt`,
      `release.json`. Output is byte-for-byte reproducible and YAML 1.1 safe (kubectl).
    - Apply-safe order: phase, weight, kind (CRDs and Namespaces first, webhooks last),
      namespace, name.
    - `nix eval .#nxube.releases.<release>.manifests.<Kind>.<name>`, `.images`, `.notes`.
    - `nix flake check` fails on invalid releases; errors name the release, instance,
      package, option path and definition file.
    - Pure evaluation: only YAML inputs need IFD, and they explain the alternative when it
      is disabled.
    - `nix flake init -t <nxube>` creates a working project.
    - Image inventory with package `extraImages`, for mirroring and proxy allowlists
      ([tutorial](tutorials/air-gapped.md)).

## cluster-deployment

**Status:** experimental

`nix run` apps to diff, validate, deploy, test and destroy releases with server-side apply,
pruning, readiness waits, locking, retention and JSON output, from offline closures.

- **Works today:**
    - `nix run .#<release>.<action>` (also `.#<release>-<action>`) for `diff`, `validate`,
      `deploy`, `test` and `destroy`, verified against Canonical Kubernetes 1.36.
    - Server-side apply (field manager `nxube`) with pruning through one ApplySet per
      phase; phases and hooks (`pre-deploy`, `post-deploy`, `test`, `pre-destroy`,
      `post-destroy`); CRDs established before their custom resources.
    - Readiness waits per phase (rollouts, Jobs, Pods, CRDs) with a timeout; failed Jobs
      show their logs.
    - `diff` lists creates, changes, prunes, orphans and recreates; `validate` runs a
      server-side dry run without changing anything.
    - Immutable-field changes are detected before applying; `--recreate` replaces the
      resources.
    - Deploy-time secrets from files or environment variables, never in the Nix store.
    - A Lease lock per release, with `--force-unlock` for stale locks.
    - Retained resources (`nxube.retain`, CRDs by default) are never pruned or destroyed.
    - Context guard, `NO_PROXY` warning, `--output json` and a shared exit-code table.
    - The apps run from their closure alone (`nix copy` it to another machine; no `nix`,
      flake source or network needed there besides the API server).
- **Limitations:**
    - Rollback means deploying an older revision of your flake; there is no release history
      in the cluster.
    - The deploy lock is a Lease in the `default` namespace, so the deploying user needs
      access to Leases there.
    - `diff`, `deploy` and `destroy` find the release's resources by listing their kinds
      in all namespaces, so the user needs list access at cluster scope for those kinds.
      When the listing fails, they stop with exit code 4 instead of treating the release
      as empty.
    - Readiness is known for built-in workloads, Jobs, Pods and CRDs; other kinds count
      as ready once applied (`nxube.dev/timeout` only changes the wait of one resource).
    - One namespace has one owner: deploy stops (exit code 4) when a namespace the release
      would create already carries `nxube.dev/release` for another release.
    - A Job deleted by its `ttlSecondsAfterFinished` before the wait reads its result is
      judged by its events (`Completed`, or a failure such as `BackoffLimitExceeded`). Events
      can be missing (the controller rate-limits them); then deploy fails with exit code 5.
      A TTL longer than the phase takes to become ready avoids relying on events.

## documentation

**Status:** experimental

This site: built with `nix build .#docs-site` in strict mode, and published from that same
build on GitHub Pages at <https://guno327.github.io/nxube/> on every push to `main`.

- **Works today:**
    - Tutorials: getting started, packages, dependencies, custom resources, secrets,
      Canonical Kubernetes, air-gapped environments and CI.
    - Reference pages generated from the code (`nix run .#generate-docs`): release and
      package options, `nxube.lib` functions, the apps with their exit codes, and the
      values of each example package. `checks.docs-reference` fails when they are out of
      date.
    - Nix code on the written pages comes from files under `examples/` and `template/`,
      included whole or as a marked section. `checks.docs-examples` fails on a ```` ```nix ````
      block written into a page, and checks each included file: release modules, packages
      and values files are evaluated and rendered, shell scripts pass shellcheck, and flakes
      are checked for `inputs` and `outputs` (`examples/flake` and the template are
      evaluated by `checks.example-flake` and `checks.template`).
    - Not evaluated: console sessions, quoted error messages, and the code in doc comments
      that the generated reference pages show.
    - `checks.docs-capabilities` fails when this page misses a specified capability.
    - A deploy happens only when the site and every `docs-*` check build; pull requests
      build and check but never deploy.
- **Limitations:**
    - The options reference does not expand `resources.<plural>.<name>`; see the
      Kubernetes API reference for resource fields.
    - The `nxube.lib` reference covers top-level attributes and the members of `crd` and
      `profiles`; the helpers inside `schema`, `phases` and `secrets` are described only
      in summary.
    - A new example package also needs a `nav` entry in `mkdocs.yml`.
