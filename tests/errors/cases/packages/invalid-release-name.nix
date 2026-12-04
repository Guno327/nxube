{ lib, nxube }:
builtins.toJSON (nxube.evalRelease { modules = [ { name = "My Release"; } ]; }).config.rendered
