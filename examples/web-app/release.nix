# Example release: the web-app package (with its Redis) in namespace `shop`.
{
  name = "shop";
  namespace = "shop";

  # Every package that declares global.imageRegistry pulls from here.
  global.imageRegistry = "registry.airgap";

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
