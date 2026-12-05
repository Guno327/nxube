# Cluster tests

Tests that need a real Kubernetes API server. They are not part of
`nix flake check`; run them against a disposable cluster (the `kube` VM):

```bash
tests/cluster/exit-codes.sh
```

`exit-codes.sh` produces every documented exit code of the apps (0–7) with
the release variants in `flake.nix` (namespace `nxube-exit-codes`, removed at
the end) and checks the `--output json` document of each run, including that
`diff` lists changed and pruned resources.

```bash
nix shell nixpkgs#git nixpkgs#jq -c tests/cluster/revisions.sh
```

`revisions.sh` is the end-to-end test: it builds a project with the web-app and
redis examples in a temporary Git repository, deploys revision 1 (two replicas,
persistent Redis), revision 2 (autoscaling, other values, no Redis volume) and
revision 1 again, each by `git+file://…?rev=` flake reference. After every
deploy, the release's resources in the cluster must equal the render of that
revision (the PVC and the HPA are pruned in turn) and `diff` must exit 0. It
ends with the test phase and destroy (namespace `nxube-e2e`).

The project's `nxube` input is a `path:` input, locked by content hash: once the
nxube checkout changes, older revisions of such a project no longer evaluate
("NAR hash mismatch"). Projects that use a hosted nxube, locked by revision, do
not have this problem.
