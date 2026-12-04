# Benchmark release correctness and evaluation laziness (task 2.9).
{ lib, nxube }:
let
  rendered = (nxube.evalRelease { modules = [ ../bench/release.nix ]; }).config.rendered;

  # A copy of the 1.36 schemas in which every top-level kind definition except
  # ConfigMap throws when forced.
  shipped = nxube.schemas."1.36";
  kindDefinitions = lib.unique (map (k: k.definition) (builtins.attrValues shipped.kinds));
  poisoned = shipped // {
    definitions = shipped.definitions // lib.genAttrs (lib.remove "io.k8s.api.core.v1.ConfigMap" kindDefinitions) (
      n: throw "nxube test: schema of ${n} was forced"
    );
    resolve = n: poisoned.definitions.${n};
  };
  lazy = nxube.internal.withSchemas { "1.36" = poisoned; };
in
{
  testBenchReleaseCoversThirtyKinds = {
    expr = builtins.length (lib.unique (map (m: m.kind) rendered)) >= 30;
    expected = true;
  };

  testBenchReleaseRendersEveryResource = {
    expr = builtins.length rendered;
    expected = 31;
  };

  testLazyConfigMapOnlyForcesNoOtherKind = {
    expr =
      (lazy.evalRelease {
        modules = [
          {
            name = "demo";
            standardLabels = false;
            resources.configmaps.settings.data.a = "1";
          }
        ];
      }).config.rendered;
    expected = [
      {
        apiVersion = "v1";
        kind = "ConfigMap";
        metadata = {
          name = "settings";
          namespace = "default";
        };
        data.a = "1";
      }
    ];
  };

  # The poisoning works: using another kind does force its schema.
  testLazyPoisonIsEffective = {
    expr =
      (builtins.tryEval (
        builtins.toJSON
          (lazy.evalRelease {
            modules = [
              {
                name = "demo";
                resources.services.web = { };
              }
            ];
          }).config.rendered
      )).success;
    expected = false;
  };
}
