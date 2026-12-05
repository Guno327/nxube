# nxube

nxube is a pure-Nix framework for packaging and deploying Kubernetes applications. It
covers what Helm is used for (parameterised, reusable, composable packages of resources)
with Nix's typed module system, pinned inputs and reproducible builds instead of Go
templates over YAML.

- Resources are typed Nix options generated from the Kubernetes OpenAPI spec, so mistakes
  fail at evaluation time, before anything reaches the cluster.
- Packages declare typed, documented values and compose through ordinary Nix.
- `nix build .#<release>` renders deterministic manifests, `nix flake check` validates every
  release, and `nix run .#<release>.deploy` applies them with server-side apply and pruning.
- Canonical Kubernetes (the `k8s` snap) is the primary target, including air-gapped clusters
  behind an HTTPS proxy.

!!! warning "Early development"
    Everything is experimental and may still change. See [Capabilities](capabilities.md)
    for what works today.

Start with [Getting started](tutorials/getting-started.md).

See [the missing page](does-not-exist.md).
