# Capabilities

What nxube can do today. Every capability in the project's specifications has an entry
here, and each change that adds, removes or alters a capability updates this page in the
same change. `nix flake check` fails if a capability is missing.

Statuses: **planned** (specified, not implemented), **experimental** (implemented, may
change), **stable**.

## resource-schema

**Status:** planned

Typed Kubernetes resource options generated from the OpenAPI spec (Kubernetes 1.36 and
1.35) and from CRD schemas, with evaluation-time validation and raw manifest input.

- **Works today:** nothing yet.
- **Limitations:** not implemented.

## packages

**Status:** planned

The Helm-replacement package model: typed values, overrides, dependencies, multiple
instances, cluster profiles, phases, tests, notes, deploy-time secrets, namespaces,
release-wide labels and image rewrites.

- **Works today:** nothing yet.
- **Limitations:** not implemented.

## manifest-rendering

**Status:** planned

Deterministic, ordered manifests and image inventories through `nix build`, pure
`nix flake check` validation, `nix eval` access and a flake template.

- **Works today:** nothing yet.
- **Limitations:** not implemented.

## cluster-deployment

**Status:** planned

`nix run` apps to diff, validate, deploy, test and destroy releases with server-side apply,
pruning, readiness waits, locking, retention and JSON output, from offline closures.

- **Works today:** nothing yet.
- **Limitations:** not implemented.

## documentation

**Status:** experimental

This site: built on Read the Docs and with `nix build .#docs-site`, in strict mode.

- **Works today:** site skeleton, strict builds, and a check that this page lists every
  specified capability.
- **Limitations:** no tutorials or generated reference yet.
