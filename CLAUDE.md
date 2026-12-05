# Kubernetes cluster access (kube VM)

You are running inside `kube`, an air-gapped Incus VM that hosts a single-node
Canonical Kubernetes cluster (the `k8s` snap). Read this before touching the
cluster or the network.

## Environment

| Item | Value |
|---|---|
| Node hostname / IP | `kube` / `10.77.0.10` (interface `enp5s0`) |
| API server | `https://10.77.0.10:6443` |
| Pod CIDR / Service CIDR | `10.1.0.0/16` / `10.152.183.0/24` |
| CNI | Cilium |
| Outbound proxy | `http://10.77.0.1:3128` (Squid on the `proxy` instance) |
| DNS | `10.77.0.1` — resolves only `*.airgap` names; external names are refused |

There is **no direct internet access**. The default route points at the proxy
host, which drops all forwarded traffic. The only way out is HTTP/HTTPS through
the Squid proxy, and Squid only allows CONNECT to port 443.

## Accessing the cluster

The simplest path, which always works, is the kubectl bundled in the snap (needs root):

```bash
sudo k8s kubectl get nodes
sudo k8s kubectl get pods -A
```

To use a plain `kubectl` as a non-root user, export the admin kubeconfig once:

```bash
mkdir -p ~/.kube
sudo k8s config > ~/.kube/config
chmod 600 ~/.kube/config
sudo snap install kubectl --classic   # goes through the proxy
kubectl get nodes
```

Cluster health:

```bash
sudo k8s status
sudo k8s status --wait-ready
```

## Proxy rules that affect cluster access

- `kubectl`, `helm`, containerd and kubelet all honour `HTTPS_PROXY`. The API
  server address must match `NO_PROXY`, or requests get sent to Squid and fail
  (Squid refuses CONNECT to 6443). `/etc/environment` sets
  `NO_PROXY=10.0.0.0/8,192.168.0.0/16,127.0.0.1,localhost,.svc,.cluster.local,.airgap`,
  which covers the node, pod and service ranges. Do not remove those entries.
- Shells started by `incus exec` do **not** load `/etc/environment`. Check with
  `env | grep -i proxy`, and if it's empty, load it:

  ```bash
  set -a; . /etc/environment; set +a
  ```

- For one-off outbound requests, pass the proxy explicitly:
  `curl -x http://10.77.0.1:3128 https://example.com`.
- Image pulls go through the proxy via a containerd systemd drop-in
  (`/etc/systemd/system/snap.k8s.containerd.service.d/http-proxy.conf`). If
  pulls fail with timeouts, check that file and run
  `sudo systemctl daemon-reload && sudo snap restart k8s`.
- If the proxy uses a domain allowlist, pulls from registries not on it fail
  with `403 Forbidden` from Squid. That is expected. Report the registry that
  needs adding instead of trying to work around it.

## Reaching workloads

Everything is reachable only from inside this VM:

- ClusterIP services: `curl http://<service-ip>:<port>` works directly from the node.
- Port-forward: `sudo k8s kubectl port-forward svc/<name> 8080:80`, then `curl localhost:8080`.
- NodePort: `curl http://10.77.0.10:<nodePort>`.
- In-cluster DNS (`*.svc.cluster.local`) resolves only inside pods, not on the node.
  To test it, use a debug pod:
  `sudo k8s kubectl run -it --rm dns-test --image=busybox --restart=Never -- nslookup kubernetes.default`

## Do not

- Do not try to bypass the proxy: don't change routes, set DNS to public
  resolvers, or tunnel traffic. The isolation is intentional.
- Do not edit `/etc/environment`, the snapd proxy settings
  (`snap get system proxy`), or the containerd drop-in unless asked.
- Do not run `sudo k8s bootstrap` again or `snap remove k8s`. The cluster is
  already bootstrapped.

# Change workflow (branches, reviews, releases)

These rules apply to every change made after task 7.3 of `add-nix-k8s-framework`
(commit `f1b8505`). Earlier work landed directly on `main`; nothing new does.

## Branches and worktrees

- Every change gets its own branch, created from an up-to-date `origin/main`, and
  its own worktree under `/home/ubuntu/nxube/.worktrees/<branch>`
  (`git worktree add -b <branch> .worktrees/<branch> origin/main`).
- Never commit to `main` or `release` directly, and never push to them. Other
  agents may be working in the main checkout (`/home/ubuntu/nxube`): leave it
  alone.
- When the change is ready (its tasks done, `nix flake check` passing), push the
  branch and open a pull request against `main`.

## Merging to `main`: two-agent review

A pull request to `main` is merged only after **two** independent agent reviews
both return APPROVE on the pull request's current head commit.

- Start each reviewer as a separate agent, read-only (no edits, commits, pushes,
  PR comments or settings changes). Give it the pull request, the diff
  (`git diff main...HEAD` in the branch's worktree) and the relevant
  `openspec/changes/<change>/` files, not the author's own conclusions. Reviewers
  do not coordinate with each other.
- Each reviewer verifies its findings (builds, checks, CI logs) and answers with
  APPROVE or REQUEST_CHANGES on the first line, then findings ranked by severity,
  blocking findings separate from nits.
- Fix every blocking finding. Any new commit on the branch voids earlier
  approvals: both reviews are run again on the new head commit.
- Record both verdicts with the head commit SHA in the pull request (a comment
  or the description). The account that opens a pull request cannot approve it
  on GitHub, so the record replaces GitHub approvals.
- Agents never merge. The user merges, preferably with "Squash and merge".

## Promoting `main` to `release`: three-agent review and full test run

`main` is promoted to `release` through a pull request from `main` to `release`,
and only when, for the exact commit being promoted, all of these hold:

1. **Three** independent agent reviews of `origin/release..origin/main`, run as
   above, all return APPROVE.
2. A complete test run passes on this VM, against the `kube` cluster:
   - `nix flake check --no-allow-import-from-derivation`
   - every `ifdChecks` output (`nix build .#ifdChecks.<name>` for each name in
     `nix eval .#ifdChecks --apply builtins.attrNames`)
   - every live cluster test in `tests/cluster/` (see its README), for example
     `tests/cluster/exit-codes.sh` and
     `nix shell nixpkgs#git nixpkgs#jq -c tests/cluster/revisions.sh`
3. The three verdicts and the test results (commands, exit status, commit SHA)
   are recorded in the promotion pull request.

A new commit on `main` before the merge voids the reviews and the test run for
the promotion. As with `main`, the user merges.
