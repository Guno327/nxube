# Writing a package

A package is a Nix module: it declares typed **values** and turns them into Kubernetes
**resources**. It plays the role of a Helm chart, but values are checked by the module
system and there are no text templates. This tutorial walks through the `redis` example
package and then uses it in a release.

## 1. The package module

```nix
--8<-- "examples/redis/package.nix"
```

The parts of a package:

| Part | Purpose |
|---|---|
| `options.values.*` | The package's settings, as typed options. A value without `default` is required. |
| `config.package` | `name`, `version`, `description`, and `notes` printed after a deploy. |
| `config.resources.<kind>.<name>` | Typed resources, exactly as in a [release](../resources.md). |
| `options.global.*` | Values the release shares with every package that declares them (see [dependencies](dependencies.md#shared-values)). |

Module arguments available to a package:

- `instance.name`, `instance.namespace`: the instance being rendered. Use the instance name in
  resource names, so the package can be installed several times.
- `release.name`, `release.namespace`, `release.profile`, `release.kubernetesMinor`: the release.
- `release.hasApi "monitoring.coreos.com/v1"` and `release.hasKind "apps/v1" "Deployment"`: what
  the cluster profile serves. Packages adapt to the profile, never to a live cluster, so
  rendering works offline.
- `release.profile.features`: the cluster's features. The `redis` example takes its default
  storage class from `features.localStorage.storageClass` (`csi-rawfile-default` on
  Canonical Kubernetes). Setting `profile.features`, or any key of it, replaces the profile's
  whole feature set, like `profile.apiResources` replaces its list. To change one feature and
  keep the others, extend the profile's features in the release module:

  ```nix
  { nxube, ... }:
  {
    profile.features = nxube.profiles.canonical-k8s.features // {
      ingress = { enabled = true; className = "nginx"; };
    };
  }
  ```
- `nxube`: the library, for helpers such as `nxube.secretRef`.

Every resource of an instance gets the standard labels
`app.kubernetes.io/{instance,name,version,managed-by}`. Labels a resource sets itself win;
`package.standardLabels = false` turns them off.

## 2. Use it in a release

```nix
{
  name = "cache";
  namespace = "data";

  instances.cache = {
    package = ./examples/redis/package.nix;
    values.persistence.size = "5Gi";
  };
}
```

Declare it in your flake with `mkFlake`:

```nix
outputs = { nixpkgs, nxube, ... }: nxube.lib.mkFlake {
  inherit nixpkgs;
  releases.cache = ./release.nix;
};
```

```console
$ nix eval --json .#nxube.releases.cache.rendered | jq -r '.[] | "\(.kind) \(.metadata.name)"'
PersistentVolumeClaim cache-data
Service cache
StatefulSet cache
$ nix build .#cache && ls result/
NOTES.txt  all.json  all.yaml  main.yaml  namespace.yaml  post-deploy.yaml  ...
```

Install the same package twice by adding a second instance with another name: names derive
from the instance, so `instances.cache-a` and `instances.cache-b` do not collide.

## 3. Values from several sources

`values` takes an attrset, a function module, a `.nix` or `.json` file, or a list of these.
Definitions merge with module-system priorities. The `web-app` example release layers a
shared file under environment settings:

```nix
--8<-- "examples/web-app/values-common.nix"
```

```nix
--8<-- "examples/web-app/release.nix"
```

!!! note "Shared files should use `lib.mkDefault`"
    Two definitions of the same value at the same priority are a conflict: there is no
    "last file wins". Defaults in shared files use `lib.mkDefault`, so environments can
    override them; `lib.mkForce` overrides everything.

YAML values files need `nxube.lib.importYAML { inherit pkgs; } ./values.yaml`, which uses
import-from-derivation. YAML is read as `kubectl` reads it: unquoted `yes`/`no`/`on`/`off`
are booleans and `0644` is octal (see [How YAML is read](../resources.md#how-yaml-is-read)).

Errors name the value and where it was set:

```
error: A definition for option `instances.storefront.values.replicas' is not of type `positive integer, meaning >0'.
```

```
error: nxube: release `shop', instance `storefront' (package `web-app' 1.0.0) is missing required value: image
```

## 4. Checks, warnings and notes

A package can reject combinations of values with `assertions`, and print `warnings`:

```nix
assertions = [
  {
    assertion = cfg.autoscaling.minReplicas <= cfg.autoscaling.maxReplicas;
    message = "autoscaling.minReplicas must not exceed autoscaling.maxReplicas";
  }
];
```

`package.notes` replaces Helm's `NOTES.txt`. The release collects the notes of all instances
in `config.notesText`.

## 5. Phases

Resources default to the `main` phase. A migration Job that must finish first goes to
`pre-deploy`:

```nix
resources.jobs.migrate = lib.mkMerge [
  { spec.template.spec = { restartPolicy = "Never"; containers = [ /* ... */ ]; }; }
  (nxube.phase "pre-deploy" { weight = -5; })
];
```

The phases, in order, are `pre-deploy`, `main`, `post-deploy`, `test`, `pre-destroy` and
`post-destroy`. They are stored as `nxube.dev/phase` and `nxube.dev/weight` annotations, and
`config.phased.<phase>` lists each phase's manifests. A weight is an integer written without
leading zeros (`"-5"`, not `"-05"`). The annotations are checked after `commonAnnotations` are
added, so an unknown phase or weight set there fails like one set on a resource.

## 6. Secrets

Secret values written in Nix end up world-readable in the Nix store, so a literal `data` or
`stringData` causes a warning. Reference the secret instead; the deploy app reads it when
applying:

```nix
resources.secrets.db.stringData.password = nxube.secretRef { file = "/run/secrets/db-password"; };
resources.secrets.api.stringData.token = nxube.secretRef { env = "API_TOKEN"; };
```

The rendered manifest holds only a `nxube-secret:v1:...` placeholder. Set
`secrets.literal = "error"` on a release to make literal secrets fail.

## 7. Rolling pods on configuration changes

`nxube.configChecksum` returns a pod template annotation that hashes the content of
ConfigMaps and Secrets. Change the content and the annotation changes, so the pods roll;
nothing else in the workload changes:

```nix
{ config, nxube, ... }:
{
  resources.deployments.web.spec.template.metadata.annotations =
    nxube.configChecksum [ config.resources.configmaps.settings config.resources.secrets.db ];
}
```

!!! warning "Secret references, not values"
    A Secret using `nxube.secretRef` holds a placeholder, so the hash covers the reference.
    A new value behind the same file or variable does not roll the pods; change the
    reference (for example `/run/secrets/db-v2`) or restart the workload yourself.

## 8. Supported Kubernetes versions

A package can declare the Kubernetes minor versions it supports (both bounds optional and
inclusive):

```nix
package.kubernetesVersions = { min = "1.30"; max = "1.36"; };
```

A release whose profile is outside the range fails:

```
error: nxube: release `demo', instance `old' (package `legacy' 0.9.0) supports Kubernetes 1.30 to 1.34, but profile `canonical-k8s' is Kubernetes 1.36.6
```

## 9. Release-wide settings

These release options work for every package, whether or not it exposes a value for them:

```nix
{
  # Create and own the namespace. It is applied before any phase and is removed only
  # by destroying this release.
  namespace = {
    name = "shop";
    create = true;
    labels."pod-security.kubernetes.io/enforce" = "restricted";
  };

  # On every resource and pod template; selectors are never changed. Evaluation
  # fails if one would change a template label that its workload's selector uses.
  commonLabels.team = "payments";
  commonAnnotations."example.com/owner" = "platform";

  images = {
    # docker.io/library/redis:7.4 -> registry.airgap/library/redis:7.4
    registries."docker.io" = "registry.airgap";
    # Matched by name without tag; the registry map applies to the result.
    replace.redis.newTag = "7.4.1";
    replace."quay.io/prometheus/node-exporter".digest = "sha256:...";
  };
}
```

`namespace = "shop";` is short for `namespace.name = "shop";`. Without `create`, the
namespace must already exist.

## 10. Values reference

Generate a Markdown reference of a package's values, with types, defaults and descriptions:

```nix
packages.x86_64-linux.redis-docs = nxube.lib.packageDocs { inherit pkgs; } ./examples/redis/package.nix;
```

In this repository, `nix build .#docs.redis` and `nix build .#docs.web-app` build the
references of the examples.
