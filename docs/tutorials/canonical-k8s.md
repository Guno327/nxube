# Deploying to Canonical Kubernetes

This tutorial deploys a release to [Canonical Kubernetes](https://documentation.ubuntu.com/canonical-kubernetes/)
(the `k8s` snap), including a cluster without direct internet access behind an HTTPS
proxy. It uses the project from [Getting started](getting-started.md); any flake built
with `nxube.lib.mkFlake` works the same way.

## 1. Cluster access

The deploy apps bring their own pinned `kubectl`, so you only need a kubeconfig. Export
the cluster's admin kubeconfig once, on a node (it needs root):

```console
$ mkdir -p ~/.kube
$ sudo k8s config > ~/.kube/config
$ chmod 600 ~/.kube/config
```

Its context is called `k8s`. Releases target the `canonical-k8s` profile by default, and
that profile names the same context, so the apps check that they talk to the intended
cluster: when the kubeconfig's current context is another one, they stop with exit code 7
and name both contexts. Pass `--context <name>` to choose a context explicitly (this skips
the check), or set `profile.context` in the release.

## 2. Proxy and `NO_PROXY`

On a machine whose only way out is an HTTP proxy, `HTTPS_PROXY` is set, and `kubectl`
honours it. The API server must then be matched by `NO_PROXY`, or requests go to the
proxy and fail. Canonical Kubernetes nodes typically have it in `/etc/environment`:

```sh
HTTPS_PROXY=http://10.77.0.1:3128
NO_PROXY=10.0.0.0/8,192.168.0.0/16,127.0.0.1,localhost,.svc,.cluster.local
```

Shells that do not read `/etc/environment` (for example `incus exec`) can load the proxy
lines with:

```console
$ set -a; eval "$(grep -i proxy /etc/environment)"; set +a
```

The apps warn when `HTTPS_PROXY` is set and the API server's address is not covered by
`NO_PROXY`. They read it as kubectl does: IP addresses, IPv4 and IPv6 CIDR ranges, domains
(`example.com` matches it and its subdomains, `.example.com` only the subdomains),
optional ports, and `*`; `localhost` and loopback addresses never go through the proxy:

```
nxube: warning: HTTPS_PROXY is set and the API server host `10.77.0.10' is not matched by NO_PROXY: requests to the API server will go through the proxy
```

Nix itself also needs the proxy to fetch inputs the first time; the apps do not, once
built (see [section 6](#6-deploy-from-another-machine)).

## 3. Images in an air-gapped cluster

Images are pulled by the cluster's containerd. List what a release needs:

```console
$ nix build .#hello && cat result/images.txt
nginx:1.29
```

If the node pulls through a proxy that allows only some registries, pulls from other
registries fail with `403 Forbidden`. Either allow those registries, or mirror the images
and rewrite them in the release, as the [air-gapped example](air-gapped.md) does:

```nix
--8<-- "examples/air-gapped/release.nix:images"
```

`result/registries.txt` lists the registries the rendered release pulls from. Some
registries serve pulls from other hosts (Docker Hub uses `registry-1.docker.io`,
`auth.docker.io` and a CDN host), which an allowlist needs too; see
[Air-gapped environments](air-gapped.md#registries-behind-an-allowlisting-proxy).

## 4. Deploy, test and remove

```console
$ nix run .#hello.diff
nxube: diff release `hello' (namespace hello, context k8s)
diff -u -N /tmp/LIVE-…/v1.Namespace..hello /tmp/MERGED-…/v1.Namespace..hello
--- /tmp/LIVE-…/v1.Namespace..hello
+++ /tmp/MERGED-…/v1.Namespace..hello
@@ -0,0 +1,17 @@
+apiVersion: v1
+kind: Namespace
…
create  Namespace   hello             (namespace)
create  ConfigMap   hello/hello-page  (main)
create  Service     hello/hello       (main)
create  Deployment  hello/hello       (main)
4 create
$ nix run .#hello.deploy
nxube: deploy release `hello' (namespace hello, context k8s)
namespace/hello applied
phase main: 3 resources
  configmap/hello-page serverside-applied
  service/hello serverside-applied
  deployment.apps/hello serverside-applied
Waiting for deployment "hello" rollout to finish: 0 of 3 updated replicas are available...
…
deployment "hello" successfully rolled out
release `hello' deployed

== hello (hello) ==
Try: kubectl -n hello port-forward svc/hello 8080:80
```

`diff` prints `kubectl diff` output for every resource that exists or can be compared
(on standard output), then one line per change and the counts (on standard error).
Resources in a namespace that does not exist yet are listed as `create` without a diff.

Deploy applies each phase with server-side apply, prunes what the release no longer
renders, waits until the phase is ready (`deploy.timeout` in the release, or
`--timeout`), and prints the release notes. Running it again changes nothing, and `diff` exits 0 when nothing would
change and 1 when something would.

Workloads are reachable from the node: `curl http://<cluster-ip>` for a ClusterIP
Service, or `sudo k8s kubectl -n hello port-forward svc/hello 8080:80`, then `curl localhost:8080`.

`nix run .#hello.test` runs the release's test phase, if it has one, and removes the test
resources afterwards. `nix run .#hello.destroy` removes the release; it asks you to type
the release name, or takes `--yes`:

```console
$ nix run .#hello.destroy -- --yes
nxube: destroy release `hello' (namespace hello, context k8s)
  Deployment.apps/hello deleted
  Service/hello deleted
  ConfigMap/hello-page deleted
  namespace/hello deleted
release `hello' destroyed
```

`nix run .#hello.deploy -- --help` lists every option and the exit codes.

## 5. Roll back

There is no release history in the cluster: the history is your flake's. To roll back,
deploy an older revision. If the project from [Getting started](getting-started.md) is
not a Git repository yet, record two revisions: first without the `values.replicas = 3;`
line from its step 5, then with it:

```console
$ # remove values.replicas = 3; from releases/hello.nix
$ git init
$ git add flake.nix flake.lock packages releases
$ git commit -m "Initial release"
$ # add values.replicas = 3; to releases/hello.nix
$ git commit -am "Show three replicas"
```

Deploy the current revision, then the previous one:

```console
$ nix run .#hello.deploy
$ git log --oneline
70fe80d Show three replicas
baa4998 Initial release
$ nix run "git+file://$PWD?rev=$(git rev-parse HEAD~1)#hello.deploy"
```

From a hosted flake, use the revision in the flake reference, for example
`nix run github:<org>/<project>/<full commit hash>#hello.deploy`. Resources that the older revision
does not render are pruned, as with any deploy.

## 6. Deploy from another machine

The apps never call `nix`: everything they run, including the rendered manifests, is in
their closure. Build them where Nix can reach the internet and copy them to a machine that
has only cluster access:

```console
$ nix build .#hello.deploy --print-out-paths
/nix/store/…-hello-deploy
$ nix copy --to ssh://admin@node /nix/store/…-hello-deploy
$ ssh admin@node /nix/store/…-hello-deploy/bin/hello-deploy
```

Paths you build yourself are unsigned, and the target's Nix accepts unsigned paths only
from root or a
[trusted user](https://nix.dev/manual/nix/latest/command-ref/conf-file.html#conf-trusted-users).
Add `admin` to `trusted-users` on the target, or sign the paths with `nix store sign` and
add the public key to `trusted-public-keys` there.

The target needs a Nix store (`/nix/store`) but no flake source, no network access besides
the API server and no proxy settings. Secrets referenced with `nxube.secretRef` are read on
the machine that runs the app.
