# Getting started

This tutorial creates a project from the nxube flake template, renders it, inspects it and
deploys it to a cluster. You need Nix with flakes enabled and, for the last step, a
kubeconfig for a cluster.

In the commands below, `github:<org>/nxube` stands for wherever you get nxube from.

## 1. Create a project

```console
$ mkdir hello && cd hello
$ nix flake init -t github:<org>/nxube
wrote: "…/hello/flake.nix"
wrote: "…/hello/packages/hello.nix"
wrote: "…/hello/packages"
wrote: "…/hello/releases/hello.nix"
wrote: "…/hello/releases"
```

Set the `nxube` input in `flake.nix` to the same location (the template ships with a
placeholder), or pass `--override-input nxube github:<org>/nxube` to the commands below.
If the directory is a Git repository, `git add` new files: flakes only see tracked files.

The project has three files. `flake.nix` turns releases into flake outputs:

```nix
--8<-- "template/flake.nix"
```

`packages/hello.nix` is a package: typed values in, Kubernetes resources out (see
[Writing a package](packages.md)):

```nix
--8<-- "template/packages/hello.nix"
```

`releases/hello.nix` installs the package once, with its values, in namespace `hello`:

```nix
--8<-- "template/releases/hello.nix"
```

## 2. Check

`nix flake check` evaluates and renders every release: types, required values, assertions
and duplicate resources. It needs no cluster and no network beyond fetching the inputs.

```console
$ nix flake check
```

## 3. Render

```console
$ nix build .#hello
$ ls result/
NOTES.txt  all.yaml        main.yaml       post-deploy.yaml   pre-deploy.yaml   registries.txt  test.yaml
all.json   images.txt      namespace.yaml  post-destroy.yaml  pre-destroy.yaml  release.json
$ cat result/images.txt
nginx:1.29
```

| File | Content |
|---|---|
| `<phase>.yaml` | the resources of each phase, in apply order |
| `namespace.yaml` | the Namespace the release owns |
| `all.yaml`, `all.json` | namespace, `pre-deploy`, `main` and `post-deploy`: what to apply |
| `images.txt`, `registries.txt` | every image the release pulls, and their registries |
| `NOTES.txt` | notes from the packages |

The same input always gives byte-identical output.

## 4. Inspect without building

Rendered resources are Nix values, so `nix eval` reads them directly:

```console
$ nix eval .#nxube.releases.hello.manifests.Deployment.hello.spec.replicas
1
$ nix eval --raw .#nxube.releases.hello.notes
== hello (hello) ==
Try: kubectl -n hello port-forward svc/hello 8080:80
$ nix eval --json .#nxube.releases.hello.images
["nginx:1.29"]
```

## 5. Change a value

Set `values.replicas = 3;` next to `values.message` in `releases/hello.nix`, then run
`nix flake check` again. A wrong type, such as `values.replicas = "3";`, fails with the
release, package, option path and file:

```
error:
       … while evaluating release `hello', instance `hello' (package `hello' 0.1.0)
       …
       error: A definition for option `instances.hello.values.replicas' is not of type `positive integer, meaning >0'. Definition values:
       - In `/nix/store/…-source/releases/hello.nix': "3"
```

The package's values are documented by `nix build .#docs.hello`.

## 6. Deploy

The flake also has apps that deploy the release with the current kubeconfig context:

```console
$ nix run .#hello.diff
nxube: diff release `hello' (namespace hello, context k8s)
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
Waiting for deployment "hello" rollout to finish: 1 of 3 updated replicas are available...
Waiting for deployment "hello" rollout to finish: 2 of 3 updated replicas are available...
deployment "hello" successfully rolled out
release `hello' deployed
…
```

Releases target Canonical Kubernetes by default and expect its kubeconfig context `k8s`;
pass `--context <name>` to deploy elsewhere. In an air-gapped cluster, the image in
`result/images.txt` must be reachable: see the `images.registries` option in
[Writing a package](packages.md#9-release-wide-settings) to pull it from a mirror.

Remove everything again with `nix run .#hello.destroy`. [Deploying to Canonical
Kubernetes](canonical-k8s.md) covers cluster access, proxies, rollbacks and deploying from
another machine.
