# Release options that work for every package (docs: Writing a package).
{
  name = "shop";

  # Create and own the namespace. It is applied before any phase and is removed only
  # by destroying this release.
  namespace = {
    name = "shop";
    create = true;
    labels."pod-security.kubernetes.io/enforce" = "restricted";
  };

  # On every resource and pod template; selectors are never changed.
  commonLabels.team = "payments";
  # On every resource's own metadata only, not on pod templates.
  commonAnnotations."example.com/owner" = "platform";

  images = {
    # docker.io/... -> registry.airgap/...
    registries."docker.io" = "registry.airgap";
    # Matched by name without tag; the registry map applies to the result:
    # redis:7.4 -> registry.airgap/library/redis:7.4.1
    replace.redis.newTag = "7.4.1";
    replace."quay.io/prometheus/node-exporter".digest =
      "sha256:0000000000000000000000000000000000000000000000000000000000000000";
  };

  instances.cache.package = ../redis/package.nix;
}
