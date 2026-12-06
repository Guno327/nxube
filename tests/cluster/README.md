# Cluster tests

Tests that need a real Kubernetes API server. They are not part of
`nix flake check`; run them against a disposable cluster (the `kube` VM),
one at a time, with a kubeconfig whose current context is that cluster. The
apps and the checks both use it; `kubectl` comes from nxube's nixpkgs when it
is not on `PATH`.

```bash
tests/cluster/exit-codes.sh
```

`exit-codes.sh` produces every documented exit code of the apps (0–7) with
the release variants in `flake.nix` (namespace `nxube-exit-codes`, removed at
the end) and checks the `--output json` document of each run, including that
`diff` lists changed and pruned resources. `jq` also comes from nxube's
nixpkgs when it is not on `PATH`. It starts with a `destroy --force-unlock`,
which removes what an earlier run left behind, including the lock of a run
that was killed. A lock is only removed once it is stale (about a minute after
the run died): while it is live, the script stops at once with
`FAIL the release is locked`. If no other run is going, wait a minute and run
again.

```bash
nix shell nixpkgs#git nixpkgs#jq -c tests/cluster/revisions.sh
```

`revisions.sh` is the end-to-end test: it builds a project with the web-app and
redis examples in a temporary Git repository, deploys revision 1 (two replicas,
persistent Redis), revision 2 (autoscaling, other values, no Redis volume) and
revision 1 again, each by `git+file://…?rev=` flake reference. After every
deploy, the release's resources in the cluster must equal the render of that
revision (the PVC and the HPA are pruned in turn) and `diff` must exit 0. It
ends with the test phase, which must run at least one test, and destroy.
Its namespace, `nxube-e2e`, is removed at the end of a passing run; a failing
run leaves it in place for inspection, and the next run removes it first.
The script first checks the release's lock: while it is live (an app of
another run is deploying, testing or destroying, or one was killed less than a
minute ago) the script stops at once, before touching the namespace. If no
other run is going, wait a minute and run again. A stale lock is cleared by the
first deploy's `--force-unlock`. Between its apps another run holds no lock, so
the check does not replace running one test at a time.
`revisions.sh` needs `git`; `jq` and `kubectl` come from nxube's nixpkgs when
they are not on `PATH`.

The project's `nxube` input is a `path:` input, locked by content hash: once the
nxube checkout changes, older revisions of such a project no longer evaluate
("NAR hash mismatch"). Projects that use a hosted nxube, locked by revision, do
not have this problem.
