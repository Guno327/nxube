# The render's release.json carries deploy.timeout, so rendering forces it.
{ nxube, ... }:
(nxube.evalRelease {
  modules = [
    {
      name = "demo";
      namespace = "apps";
      deploy.timeout = "0s";
    }
  ];
}).config.deploy.timeout
