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
