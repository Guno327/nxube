{ lib, nxube }:
modules:
builtins.toJSON (nxube.evalRelease { modules = [ { name = "demo"; namespace = "apps"; } ] ++ modules; }).config.rendered
