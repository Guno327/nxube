# Example release: the web-app package (with its Redis) in namespace `shop`.
{
  name = "shop";
  namespace = "shop";

  # --8<-- [start:global]
  # Every package that declares global.imageRegistry pulls from here.
  global.imageRegistry = "registry.airgap";
  # --8<-- [end:global]

  instances.storefront = {
    package = ./package.nix;
    values = [
      ./values-common.nix
      {
        ingress = {
          enable = true;
          host = "shop.airgap";
          className = "cilium";
        };
        autoscaling.enable = true;
        env.LOG_LEVEL = "warn";
      }
    ];
  };
}
