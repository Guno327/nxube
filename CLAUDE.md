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
(commit `f1b8505`). From now on, no change reaches `main` or `release` except
through a pull request that meets the rules below. OpenSpec work has its own
branch, without those rules, until it is synced to `main`.

Agent shells often lack `nix` on `PATH` (sourcing `/etc/environment` resets it).
Add it with `export PATH=/nix/var/nix/profiles/default/bin:$PATH`.

## OpenSpec work: the `openspec` branch

All work under `openspec/` happens on the long-lived `openspec` branch on
GitHub: new changes (`proposal.md`, `design.md`, `tasks.md`, `specs/`,
`.openspec.yaml`), editing and ticking tasks, editing specs, archiving, and
`openspec/config.yaml`. Commits there need no pull request and no review:
commit and push directly.

- Change only `openspec/` on this branch. Anything else (code, tests, docs,
  `docs/capabilities.md`, this file) goes on a normal change branch, and those
  branches do not edit `openspec/`.
- Tick a change's tasks, and archive a change, only after the code pull request
  they describe has been merged into `main`.

Every task gets its own short-lived worktree of `origin/openspec`, so agents
never share a checkout:

```bash
git -C /home/ubuntu/nxube fetch origin
# first time only, if `origin/openspec` does not exist yet (a rejection means
# another agent just created it: fetch again and go on):
git -C /home/ubuntu/nxube rev-parse --verify -q origin/openspec || git -C /home/ubuntu/nxube push origin origin/main:refs/heads/openspec
git -C /home/ubuntu/nxube worktree add --detach /home/ubuntu/nxube/.worktrees/openspec-<task> origin/openspec
cd /home/ubuntu/nxube/.worktrees/openspec-<task>
git merge origin/main   # keep it current with main
```

If that merge (or any merge below) conflicts, resolve the conflict in the
worktree and commit the merge; never rebase instead.

Commit, then `git push origin HEAD:openspec`. If the push is rejected,
`git fetch origin && git merge origin/openspec` and push again. Never rebase
and never force-push `openspec`. When done, remove the worktree
(`git -C /home/ubuntu/nxube worktree remove /home/ubuntu/nxube/.worktrees/openspec-<task>`).

**Syncing to `main`** goes through a normal pull request with the two-agent
review below, opened from a frozen snapshot of `openspec`, never from
`openspec` itself, so that pushes to `openspec` during the review do not move
the pull request. Open one when an implementation needs the specs on `main`,
or to batch up planning work:

1. In a task worktree as above (with `origin/main` merged in), run
   `nix flake check --no-allow-import-from-derivation`. The `ifdChecks` do not
   read `openspec/`, so they are not needed here. A spec that introduces a
   capability name with no `## <name>` heading in `docs/capabilities.md` fails
   `checks.docs-capabilities`: first add the capability's entry (heading,
   status **planned**, summary) on a normal change branch and get it merged.
2. Push the result to `openspec` (`git push origin HEAD:openspec`), then to a
   new snapshot branch. The block below first looks for a snapshot branch
   that already holds this commit (pushed by another agent or by an earlier
   shell of yours, whether or not its pull request is open yet), and pushes
   only if there is none. The push is refused if the branch already exists; a
   plain push would fast-forward another sync's snapshot (and its pull
   request) made in the same minute. Run it as one block: it stops at the
   first command that fails.

   ```bash
   head=$(git rev-parse HEAD) &&
   frozen=$(git ls-remote origin 'refs/heads/openspec-sync-*') &&
   frozen=$(awk -v h="$head" '$1 == h { sub("^refs/heads/", "", $2); print $2 }' <<<"$frozen") &&
   if [[ -n $frozen ]]; then echo "already frozen as: $frozen"; false; else
     name=openspec-sync-$(date -u +%Y%m%d-%H%M) &&
     git push --force-with-lease="refs/heads/$name:" origin "HEAD:refs/heads/$name"
   fi
   ```

   - `[new branch]`: the snapshot is yours. Note `$name`: a later shell
     cannot recompute it.
   - `already frozen as: <branch>`: this commit already has a snapshot. Look
     it up with `gh pr list --head <branch> --state all`. If its pull request
     is open, stop: that sync is under way. If it was merged, there is
     nothing new to sync. If it was closed after a review, its findings must
     first be fixed on `openspec`, which gives a new commit and so a new
     snapshot. If it has none, and you pushed that branch yourself in an
     earlier shell, open the pull request from it; if someone else did, stop
     and let them open it.
   - `Everything up-to-date`: another agent pushed the same commit under the
     same name a moment ago; handle it as `already frozen as: $name`.
   - Refused (`stale info`): another commit holds the name. Wait for the next
     minute and run the block again (it recomputes `$name`).
   - Any other failure (no network, a `git` error): nothing was pushed;
     fix the cause and run the block again.
3. Open the pull request from the snapshot branch to `main`. Never
   push to a snapshot branch after that; if a review needs changes, make them
   on `openspec`, close the pull request and open a new snapshot.

The user merges sync pull requests with "Create a merge commit", never a squash
or rebase, so that `openspec` keeps sharing history with `main`.

## Branches and worktrees

- Every change gets its own branch, created from an up-to-date `origin/main`, and
  its own worktree under `/home/ubuntu/nxube/.worktrees/<branch>`. These commands
  work from any directory:

  ```bash
  git -C /home/ubuntu/nxube fetch origin
  git -C /home/ubuntu/nxube worktree add --no-track -b <branch> /home/ubuntu/nxube/.worktrees/<branch> origin/main
  ```

- Never commit to `main` or `release` directly, and never push to them. Other
  agents may be working in the main checkout (`/home/ubuntu/nxube`): leave it
  alone. Its local `main` can be stale, so compare against `origin/main`.
- When the change is ready (its tasks done, and both
  `nix flake check --no-allow-import-from-derivation` and every `ifdChecks`
  output passing; see the release test run below), push it with
  `git push -u origin <branch>` and open a pull request against `main`.

## Merging to `main`: two-agent review

A pull request to `main` is merged only after **two** independent agent reviews
both return APPROVE on the pull request's current head commit, and no review of
that commit is left at REQUEST_CHANGES.

- Push first. Before starting reviewers, check that the pushed head is the
  commit to review: `gh pr view <n> --json headRefOid -q .headRefOid` must equal
  the SHA you pushed (`git rev-parse HEAD` in the worktree you pushed from).
- Start each reviewer as a fresh, separate agent, never a fork of the author's
  session, and read-only (no edits, commits, pushes, PR comments, commit
  statuses or settings changes). Give it the pull request number, the head
  SHA, the diff (`git fetch origin && git diff origin/main...<head-sha>`) and
  the relevant `openspec/changes/<change>/` files (on `origin/openspec` if
  they are not on `main` yet), not the author's own conclusions. Reviewers do
  not coordinate with each other.
- Each reviewer confirms that the PR head equals the SHA it was given, verifies
  its findings (builds, checks, CI logs), and answers with APPROVE or
  REQUEST_CHANGES on the first line, then findings ranked by severity, blocking
  findings separate from nits.
- Post **every** review run in full as its own pull request comment
  (`gh pr comment <n> -F <file>`), whatever its verdict: the verdict, the head
  SHA it reviewed, what was verified, and every finding with file:line. Never
  leave out a review, and never run extra reviews to outvote a REQUEST_CHANGES.
  The user reads these comments to decide on the merge, and checks that their
  SHA is the PR's head. The account that opens a pull request cannot approve it
  on GitHub, so these comments replace GitHub approvals.
- Reviews are lettered A, B, C… in the order they are started on the pull
  request. The letters continue across commits: after a new push, the
  re-reviews take the next unused letters (for example A and B on the first
  head, C and D on the next; a promotion's three reviews take three letters,
  and a new promotion attempt on the same pull request goes on from there), so
  each letter names exactly one review. A review that was started but returned
  nothing (crashed, cancelled) still uses its letter: say so in a pull request
  comment, and give its replacement the next letter.
- After posting a review's comment, the agent that started the review (the
  pull request's author, or for a promotion the agent running it) signs it off
  on the commit it reviewed with a commit status, so it shows in the pull
  request's checks.
  `<X>` is the review's letter, `<state>` is `success` for APPROVE and
  `failure` for REQUEST_CHANGES, and `<comment-url>` is the review's comment:

  ```bash
  gh api -X POST repos/Guno327/nxube/statuses/<sha> -f state=<state> \
    -f context=agent-review/<X> -f target_url=<comment-url> \
    -f description="Agent review <X>: <verdict> at <short-sha>"
  ```

  GitHub shows only the latest status for each context: never reuse a letter on
  the pull request and never overwrite an existing `agent-review/*` status. A
  status belongs to one commit, so a new push leaves the new head without
  sign-offs until it is reviewed again. All statuses come from the same account;
  the review comments remain the record.
- Fix every blocking finding. If you disagree with one, say why in a pull
  request comment and leave the decision to the user; do not dismiss it
  yourself. Any new commit on the branch voids earlier approvals: both reviews
  are run again on the new head commit, and posted again.
- Agents never merge. The user merges pull requests into `main`, preferably with
  "Squash and merge".

## Promoting `main` to `release`: three-agent review and full test run

`main` is promoted to `release` through a pull request from `main` to `release`.
Pick the commit to promote, `<sha>`, as the current head of `origin/main`, and
create a worktree of it for the test run:

```bash
git -C /home/ubuntu/nxube fetch origin
git -C /home/ubuntu/nxube worktree add --detach /home/ubuntu/nxube/.worktrees/promote-<sha> <sha>
```

The pull request is merged only when, for that exact commit, all of these hold:

1. **Three** independent agent reviews of `origin/release..<sha>`, run and
   posted as above (all of them, whatever their verdict), all return APPROVE.
2. A complete test run passes on this VM, against the `kube` cluster, in the
   `promote-<sha>` worktree (never in the main checkout). Run the commands from
   the worktree's root, and only one cluster test run at a time: the cluster
   tests use fixed namespaces.

   ```bash
   cd /home/ubuntu/nxube/.worktrees/promote-<sha>
   ```

   - `nix flake check --no-allow-import-from-derivation`
   - every `ifdChecks` output (`nix build .#ifdChecks.<name>` for each name in
     `nix eval .#ifdChecks --apply builtins.attrNames`)
   - the evaluation benchmark: `nix run .#bench` (fails over its time budget)
   - every script in `tests/cluster/`, as its README says to run it. Currently:
     `tests/cluster/exit-codes.sh` and
     `nix shell nixpkgs#git nixpkgs#jq -c tests/cluster/revisions.sh`
3. Each of the three reviews is posted in full as its own comment on the
   promotion pull request and signed off as above, but with the context
   `promote-review/<X>` on `<sha>` (again: never reuse a letter on the pull
   request, and never overwrite a review status). The test results (commands,
   exit status, commit SHA) are posted in another comment and recorded with the
   same command, using context `promote-tests`, `success` if every command
   passed (otherwise `failure`), that comment as `target_url` and the
   description `Promotion tests: <passed|failed> at <short-sha>`.

   `promote-tests` is the one status that may be set again on the same SHA. If
   a run fails for a reason outside the commit (for example the cluster or the
   proxy was down, or a lock was left by a run killed less than a minute
   earlier), its failure comment stays posted as the record; once the cause is
   fixed, a new complete run is posted as a new comment that links the failed
   one and says what was fixed, and `promote-tests` is set again to the new
   run's result, pointing at the new comment. A failure caused by the commit
   itself (its code or its tests, flaky ones included) is fixed through a pull
   request to `main`, and the promotion starts again on the new head. If the
   cause cannot be identified, do not rerun: report the failure on the pull
   request and leave the decision to the user.

A new commit on `main` before the merge voids the reviews and the test run for
the promotion. Remove the `promote-<sha>` worktree once the promotion is merged
or abandoned. The user merges promotion pull requests with "Create a merge
commit", **never a squash or rebase**, so that `release` keeps sharing history
with `main` and the next promotion shows only what changed since this one.

If `release` shares no history with `main` (as when it holds only the initial
commit), GitHub cannot open the promotion pull request. Agents never force-push
`release` to fix that: stop and ask the user to point `release` at a commit of
`main`.
