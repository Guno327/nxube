# nxube's own labels (the owned namespace's nxube.dev/release) cannot be overridden.
{ lib, nxube }:
builtins.toJSON
  (nxube.evalRelease {
    modules = [
      {
        name = "demo";
        namespace = {
          name = "apps";
          create = true;
        };
        commonLabels."nxube.dev/release" = "other";
      }
    ];
  }).config.namespaceManifest
