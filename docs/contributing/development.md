# Development environment

How the development machine (`kube`) and its test cluster are set up.

## Target cluster (`kube`)

Recorded 2026-12-04 after bootstrapping the cluster with `sudo k8s bootstrap` (default settings).

| Item | Value |
|---|---|
| Host | `kube` / `10.77.0.10`, Ubuntu 24.04.5 LTS, kernel 6.8.0-151 (amd64) |
| Snap | `k8s` v1.36.6, rev 6100, track `1.36-classic/stable` |
| Server version | `v1.36.6` (`sudo k8s kubectl version`) |
| API server | `https://10.77.0.10:6443` |
| Container runtime | containerd 2.3.3 |
| Datastore | etcd, single node, no HA |
| kubeconfig context | `k8s` (cluster `k8s`, user `k8s-user`) |

### Enabled features (`sudo k8s status`)

| Feature | State |
|---|---|
| network | enabled (Cilium) |
| dns | enabled (CoreDNS at `10.152.183.193`) |
| local-storage | enabled at `/var/snap/k8s/common/rawfile-storage`, StorageClass `csi-rawfile-default` (default, `WaitForFirstConsumer`) |
| gateway | enabled, GatewayClass `ck-gateway` (`io.cilium/gateway-controller`) |
| ingress | disabled |
| load-balancer | disabled |
| metrics-server | running (`metrics.k8s.io/v1beta1`) |

### Served API group/versions (input for `profiles.canonical-k8s`)

```
admissionregistration.k8s.io/v1 apiextensions.k8s.io/v1 apiregistration.k8s.io/v1
apps/v1 authentication.k8s.io/v1 authorization.k8s.io/v1 autoscaling/v1 autoscaling/v2
batch/v1 certificates.k8s.io/v1 cilium.io/v2 cilium.io/v2alpha1 coordination.k8s.io/v1
discovery.k8s.io/v1 events.k8s.io/v1 flowcontrol.apiserver.k8s.io/v1
gateway.networking.k8s.io/v1 gateway.networking.k8s.io/v1beta1 k8sd.io/v1alpha
metrics.k8s.io/v1beta1 networking.k8s.io/v1 node.k8s.io/v1 policy/v1
rbac.authorization.k8s.io/v1 resource.k8s.io/v1 scheduling.k8s.io/v1 storage.k8s.io/v1 v1
```

CRDs installed by default: Cilium (`*.cilium.io`), Gateway API (`gatewayclasses`,
`gateways`, `httproutes`, `grpcroutes`, `referencegrants`, `backendtlspolicies`) and
`upgrades.k8sd.io`.

Schemas to ship: Kubernetes **1.36** and **1.35**.

### Kubeconfig

```bash
mkdir -p ~/.kube
sudo k8s config > ~/.kube/config
chmod 600 ~/.kube/config
```

Verified with `sudo k8s kubectl --kubeconfig ~/.kube/config get nodes` (node `Ready`).
Also verified from the Nix environment (see below).

## Proxy reachability

Through Squid (`http://10.77.0.1:3128`), all of these returned 200/301 on 2026-12-04:
`nixos.org`, `releases.nixos.org`, `cache.nixos.org`, `github.com`, `codeload.github.com`,
`api.github.com`, `raw.githubusercontent.com`, `dl.k8s.io`, `install.determinate.systems`.
No domain allowlist blocked anything Nix needs.

## Nix environment

Decision: run Nix directly on `kube`. Installed 2026-12-04.

| Item | Value |
|---|---|
| Nix | Determinate Nix 3.24.4 (Nix 2.35.6), multi-user, daemon `nix-daemon.service` (`determinate-nixd`) |
| Flakes | enabled by default (`extra-experimental-features = nix-command flakes`) |
| Config | `/etc/nix/nix.conf` is managed by Determinate: put local settings in `/etc/nix/nix.custom.conf` |
| Shell setup | `. /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh` (non-login shells, e.g. `incus exec`) |

### Proxy for the Nix daemon

The daemon does the fetching and does not read `/etc/environment`, so without this
drop-in every substituter fails with "Could not resolve host":

```ini
# /etc/systemd/system/nix-daemon.service.d/proxy.conf
[Service]
Environment="https_proxy=http://10.77.0.1:3128" "http_proxy=http://10.77.0.1:3128" "HTTPS_PROXY=http://10.77.0.1:3128" "HTTP_PROXY=http://10.77.0.1:3128"
Environment="no_proxy=10.0.0.0/8,192.168.0.0/16,127.0.0.1,localhost,.svc,.cluster.local,.airgap" "NO_PROXY=10.0.0.0/8,192.168.0.0/16,127.0.0.1,localhost,.svc,.cluster.local,.airgap"
```

Apply with `sudo systemctl daemon-reload && sudo systemctl restart nix-daemon`.

### Verification

- `nix flake metadata github:NixOS/nixpkgs/nixos-unstable` resolves
  (locked `c555305170f8bdcc9d420912c04cdf3d6d61d08c`, 2026-12-01).
- Substitution from `cache.nixos.org` works.
- `kubectl` 1.37.2 from that nixpkgs: `kubectl --kubeconfig ~/.kube/config get nodes`
  shows `kube` `Ready` (v1.36.6). A 1.37 client is within the supported skew of a 1.36
  server, but the deploy apps should pin a kubectl matching the cluster minor.

### Tooling notes

- OpenSpec: `OPENSPEC_TELEMETRY=0 nix shell nixpkgs#openspec -c openspec validate <change> --strict`.

## Evaluation benchmark

`nix run .#bench [-- runs [budget-seconds]]` evaluates and renders the benchmark release
(`tests/bench/release.nix`: 31 resources of 31 built-in kinds, with full pod specs) with
`nix-instantiate --eval --strict` and fails if the median wall time exceeds the budget
(default 2.0 s). `runs` (default 5) must be a positive integer and the budget a number of
seconds; anything else exits 2.

| Date | Machine | Median wall | CPU | Thunks | Heap |
|---|---|---|---|---|---|
| 2026-12-04 | `kube` (this VM), Nix 2.35.6 from pinned nixpkgs | 0.475 s (7 runs) | 338 ms | 542,696 | 384 MiB |

Laziness is tested separately: `testLazyConfigMapOnlyForcesNoOtherKind` evaluates a
ConfigMap-only release against schemas in which every other kind's definition throws.

## Publishing the site

The site is published on GitHub Pages at <https://guno327.github.io/nxube/> by the `docs`
workflow (`.github/workflows/docs.yml`), from the same `nix build .#docs-site` as a local
build.

- Every pull request builds the site and every flake check whose name starts with
  `docs-`. It never deploys.
- A push to `main` does the same and then deploys. If the build or any `docs-*` check
  fails, nothing is deployed and the previous site stays live.
- To republish `main` by hand: `gh workflow run docs.yml --ref main`.

A new docs check gates deploys automatically if its name starts with `docs-`. Because the
site is served under `/nxube/`, `site_url` in `mkdocs.yml` must stay in step with the
Pages URL. Pages itself is enabled with source "GitHub Actions" (repository Settings →
Pages).

## Code on documentation pages

Pages never hold Nix code of their own (design D19): a ```` ```nix ```` block contains
only snippet includes of files under `examples/` or `template/`, and
`checks.docs-examples` fails on any other content. Include a whole file with
`--8<-- "examples/<dir>/<file>.nix"`. To show part of a file, mark it in the file and
include the section:

```text
# in the file
  # ;--8<-- [start:dependency]
  dependencies.redis = { ... };
  # ;--8<-- [end:dependency]

# on the page
;--8<-- "examples/web-app/package.nix:dependency"
```

The markers are dropped when the whole file is included, and the section is shown
unindented. The check evaluates every included file by kind (see the header of
`tests/docs-examples.nix`), so a new example must evaluate and render on its own.

## Generated reference

The pages under `docs/reference/generated/` are generated and committed, so they can be
read and reviewed in the repository. After changing an option, a doc comment on a
`nxube.lib` attribute, the apps' usage text or an example package, run from the
repository root:

```bash
nix run .#generate-docs
git add docs/reference/generated
```

`checks.docs-reference` regenerates the pages and fails, naming each out-of-date page,
when they differ from the committed ones. Every public `nxube.lib` attribute needs a
doc comment (the `#` lines directly above its definition in `lib/`); the generator
fails and names any attribute without one. A new example package in
`examples/packages.nix` also needs an entry in the `nav` of `mkdocs.yml`.

## Checks and import-from-derivation

`nix flake check` runs every check that needs no cluster, and it passes with
`--no-allow-import-from-derivation`: no check reads YAML at evaluation time. The tests of
the YAML inputs (`importYAML`, `crd.fromYAML`, YAML values files) need
import-from-derivation by nature, so they live outside `checks`:

```bash
nix build .#ifdChecks.crd-from-yaml .#ifdChecks.manifests-from-yaml .#ifdChecks.values-from-yaml
```

Verified 2026-12-05: `nix flake check --no-allow-import-from-derivation` passes (29
checks), the three `ifdChecks` build with import-from-derivation allowed, and fail without
it naming the YAML file's derivation. Use `--no-eval-cache` when checking that last
point: a cached evaluation does not repeat the import.

Tests that need a cluster are under `tests/cluster/` (see the README there).
