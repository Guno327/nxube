{ lib, nxube }:
{
  testLibraryVersionIsString = {
    expr = builtins.isString nxube.version;
    expected = true;
  };

  # The module system is the foundation of releases and packages (design D1).
  testModuleSystemTypedOption = {
    expr =
      (lib.evalModules {
        modules = [
          { options.replicas = lib.mkOption { type = lib.types.int; }; }
          { replicas = 3; }
        ];
      }).config.replicas;
    expected = 3;
  };
}
