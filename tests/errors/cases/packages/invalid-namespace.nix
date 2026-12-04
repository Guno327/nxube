{ lib, nxube }:
builtins.toJSON (nxube.evalRelease { modules = [ { name = "demo"; namespace = "Apps"; resources.configmaps.c = { }; } ]; }).config.rendered
