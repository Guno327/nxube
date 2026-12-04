# A wrong-typed value must fail and name the option path and expected type.
{ lib, nxube }:
(lib.evalModules {
  modules = [
    { options.replicas = lib.mkOption { type = lib.types.int; }; }
    { replicas = "three"; }
  ];
}).config.replicas
