# Dependencies

A package can include other packages, as Helm charts include subcharts. The `web-app`
example depends on the [`redis` package](packages.md) and lets the release turn it off.

## Declaring a dependency

```nix
--8<-- "examples/web-app/package.nix"
```

The `dependencies.redis` block is the whole dependency declaration:

```nix
dependencies.redis = {
  package = ../redis/package.nix;
  inherit (cfg.redis) enable;
  values.persistence.enable = cfg.redis.persistence;
};
```

- The dependency becomes instance `<instance>-redis` (here `storefront-redis`), in the
  parent's namespace unless `namespace` is set. Its resource names derive from that name,
  which is how the parent knows the Service is `${instance.name}-redis`.
- `values` passes the parent's values down. The dependency's own types still apply: a wrong
  type fails with the full path, such as
  `instances.storefront.dependencies.redis.values.persistence.size`.
- `enable = false` renders nothing from the dependency.
- Dependencies can have dependencies of their own.

## Configuring from the release

A release sets the parent's values; the parent decides what reaches the dependency:

```nix
instances.storefront = {
  package = ./examples/web-app/package.nix;
  values = {
    image = "shop/web-app:1.0.0";
    redis.enable = false; # use an external Redis
  };
};
```

## Shared values

Some settings concern every package, such as the registry images come from. A release sets
them once under `global`:

```nix
global.imageRegistry = "registry.airgap";
```

Each package that wants a shared value declares it under `options.global`; both examples
declare `global.imageRegistry`. A package receives only the keys it declares, and setting a
key that no package declares is an error, so typos do not pass silently. A disabled instance
or dependency counts as declaring the keys it declares itself (not those of its own
dependencies), so switching off the only package that uses a shared value does not make the
release fail:

```
error: nxube: release `shop': global value `imageRegistyr' not declared by any package (declared: imageRegistry)
```

## The example release

```nix
--8<-- "examples/web-app/release.nix"
```

renders:

```
PersistentVolumeClaim   shop/storefront-redis-data
Service                 shop/storefront
Service                 shop/storefront-redis
Deployment              shop/storefront
StatefulSet             shop/storefront-redis
HorizontalPodAutoscaler shop/storefront
Ingress                 shop/storefront
Job                     shop/storefront-test   (test phase: run by the test app only)
```

A resource defined twice with different contents (for example, two dependencies creating
the same ConfigMap) fails and lists both definitions. Identical duplicates are kept once.
