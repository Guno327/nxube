{ lib, nxube }:
builtins.toJSON (nxube.evalRelease { modules = [ { name = "demo"; resources."certificates.cert-manager.io".x = { }; } ]; }).config.rendered
