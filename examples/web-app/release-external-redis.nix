# The web-app with an external Redis instead of its dependency (docs: Dependencies).
{
  name = "shop";
  namespace = "shop";

  # --8<-- [start:instance]
  instances.storefront = {
    package = ./package.nix;
    values = {
      image = "shop/web-app:1.0.0";
      redis.enable = false; # use an external Redis
    };
  };
  # --8<-- [end:instance]
}
