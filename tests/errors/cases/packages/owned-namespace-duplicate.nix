{ lib, nxube }:
builtins.toJSON (nxube.evalRelease {
  modules = [ { name = "demo"; namespace = { name = "apps"; create = true; }; _file = "ns.nix"; resources.namespaces.apps = { }; } ];
}).config.rendered
