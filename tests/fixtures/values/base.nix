# Shared values for every environment. Values that environments override are
# set with mkDefault: equal-priority definitions conflict instead of
# "last file wins".
{ lib, ... }:
{
  image = "registry.airgap/web:1.2.0";
  replicas = lib.mkDefault 2;
}
