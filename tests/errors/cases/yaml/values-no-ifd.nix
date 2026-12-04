{ lib, nxube, pkgs }:
builtins.toJSON (nxube.evalRelease {
  modules = [
    {
      name = "demo";
      instances.web = {
        package = ../../../fixtures/packages/web.nix;
        values = nxube.importYAML { inherit pkgs; } ../../../fixtures/values/values.yaml;
      };
    }
  ];
}).config.rendered
