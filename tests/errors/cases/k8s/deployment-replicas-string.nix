# A real generated schema rejects a wrong type deep inside a Deployment.
{ lib, nxube }:
let
  s = nxube.schema.load ../../../../schemas/k8s-1.36;
  type = nxube.schema.toType { inherit (s) resolve; } { "$ref" = "#/definitions/io.k8s.api.apps.v1.Deployment"; };
in
builtins.toJSON (lib.evalModules {
  modules = [
    { options.v = lib.mkOption { inherit type; }; }
    { v.spec = { replicas = "three"; selector = { }; template = { }; }; }
  ];
}).config.v
