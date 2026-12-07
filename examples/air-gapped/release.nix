# Example release: the shop, with every image pulled from a mirror inside the
# air-gapped network (docs: Air-gapped environments).
{
  name = "shop";
  namespace = "shop";

  instances.storefront = {
    package = ../web-app/package.nix;
    values = ../web-app/values-common.nix;
  };

  # --8<-- [start:images]
  images = {
    # Images from Docker Hub come from the mirror instead. Bare names such as
    # `redis:7.4` count as docker.io/library/redis:7.4.
    registries."docker.io" = "registry.airgap";

    # Pin one image to a tested tag; the registry map applies to the result.
    replace."redis".newTag = "7.4.2";
  };
  # --8<-- [end:images]

  # Images no pod spec names but the cluster still pulls, such as a debug
  # image for `kubectl debug`: listed in the inventory and mirrored too.
  extraImages = [ "nicolaka/netshoot:v0.14" ];
}
