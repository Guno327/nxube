# Air-gapped environments

An air-gapped cluster cannot pull images from public registries, and the machine that
deploys may have no internet access either. Each of these needs to be handled:

1. **Images**: know which images a release pulls, mirror them, and make the release
   pull from the mirror.
2. **Registries behind a proxy**: when nodes pull through an allowlisting proxy, know
   which registries to allow.
3. **The deploy apps**: build them where Nix has network access and copy them, with
   everything they run, to the machine that deploys.

## The example release

This release deploys the `web-app` package (with its Redis) and pulls every Docker Hub
image from a mirror at `registry.airgap`:

```nix
--8<-- "examples/air-gapped/release.nix"
```

- `images.registries` rewrites the registry of every image in every pod spec of the
  built-in workloads (Deployments, StatefulSets, DaemonSets, Jobs, CronJobs and Pods),
  whatever package it comes from. Docker Hub names are normalised first: `redis:7.4`,
  `docker.io/redis:7.4` and `index.docker.io/library/redis:7.4` are all
  `docker.io/library/redis:7.4`, so each becomes `registry.airgap/library/redis:7.4`.
- `images.replace` matches an original image name (without tag or digest) and sets
  `newName`, `newTag` or `digest`; the registry map then applies to the result. A tag
  or digest in the key or in `newName` is an error: set them with `newTag` or `digest`.
- `extraImages` (also available to packages) lists images the cluster pulls that no pod
  spec names, so the inventory is complete.

Images in custom resources are left alone, because nxube cannot know which fields hold
images. Set them through the package's values.

## The image inventory

Every render lists the images and registries it pulls from. They are computed from the
transformed resources, so they show what the cluster will really pull:

```console
$ nix build .#shop
$ cat result/images.txt
registry.airgap/library/busybox:1.37
registry.airgap/library/redis:7.4.2
registry.airgap/nicolaka/netshoot:v0.14
registry.airgap/shop/web-app:1.0.0
$ cat result/registries.txt
registry.airgap
```

The same lists are available without building anything:

```console
$ nix eval .#nxube.releases.shop.images
[ "registry.airgap/library/busybox:1.37" "registry.airgap/library/redis:7.4.2" "registry.airgap/nicolaka/netshoot:v0.14" "registry.airgap/shop/web-app:1.0.0" ]
```

## Mirroring the images

With a registry map like the one above, a mirrored image keeps its path, so the source of
each image follows from the inventory. With [skopeo](https://github.com/containers/skopeo),
run on a machine that can reach both registries:

```console
$ sed 's|^registry.airgap/|docker.io/|' result/images.txt | while read -r image; do
>   skopeo copy --all "docker://$image" "docker://registry.airgap/${image#docker.io/}"
> done
```

Rendering the release without `images` gives the original names, if your mirror layout
differs.

## Registries behind an allowlisting proxy

When the nodes pull through an HTTPS proxy with a domain allowlist (as Squid often is),
pulls from registries that are not allowed fail with `403 Forbidden` and the pods stay in
`ImagePullBackOff`. `result/registries.txt` lists the registries the release pulls from,
by the name in the image reference. That is where the allowlist starts, but it is not
always the whole list, because some registries serve pulls from other hosts:

- `docker.io` (Docker Hub, and every bare name such as `redis:7.4`): containerd pulls from
  `registry-1.docker.io`, gets tokens from `auth.docker.io` and downloads layers from a
  CDN host, `production.cloudflare.docker.com`. Docker's documentation on allowlisting
  Docker Hub names the current hosts; allow those rather than `docker.io`.
- Other registries, such as `ghcr.io`, `quay.io` and `registry.k8s.io`, redirect layer
  downloads to a storage or CDN host that must be allowed too. A pull that gets its
  manifest but fails on a layer with `403` points at one of these.

A release that maps every image to an internal mirror only needs the mirror.

## Deploying without network access

The deploy apps never run `nix`: kubectl, jq, yq and the rendered manifests are all part
of their closure. Build the app where Nix can fetch, export the closure to a file-based
binary cache (a USB drive, an artifact store), and import it on the machine that deploys:

```console
$ nix build .#shop.deploy --print-out-paths
/nix/store/…-shop-deploy
$ nix copy --to file:///media/usb/nxube /nix/store/…-shop-deploy
```

On the machine that deploys, which needs Nix but no network access besides the API server:

```console
$ sudo nix copy --from file:///media/usb/nxube --no-check-sigs /nix/store/…-shop-deploy
$ /nix/store/…-shop-deploy/bin/shop-deploy
```

`--no-check-sigs` accepts the unsigned paths; it needs root or a
[trusted user](https://nix.dev/manual/nix/latest/command-ref/conf-file.html#conf-trusted-users).
To avoid it, sign the paths with `nix store sign` and add the public key to
`trusted-public-keys` on the target. Do the same for the other apps you need
(`shop.diff`, `shop.destroy`, ...), or copy several paths in one `nix copy`. With SSH access
to the target, `nix copy --to ssh://host` does both steps at once; it needs the same trusted
user or signatures (see
[Canonical Kubernetes](canonical-k8s.md#6-deploy-from-another-machine)).

The flake itself is evaluated only where the apps are built, so the deploying machine
needs neither the flake source nor a proxy.
