# Values shared by every environment. mkDefault lets an environment override
# them without a conflict.
{ lib, ... }:
{
  image = lib.mkDefault "shop/web-app:1.0.0";
  env.LOG_LEVEL = lib.mkDefault "info";
}
