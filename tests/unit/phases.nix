# Phases, weights, test resources, assertions and notes (task 3.6).
{ lib, nxube }:
let
  eval =
    modules:
    (nxube.evalRelease {
      modules = [
        {
          name = "demo";
          namespace = "apps";
          standardLabels = false;
        }
      ] ++ modules;
    }).config;
  names = ms: map (m: m.metadata.name) ms;
  migrateJob = {
    spec.template.spec = {
      restartPolicy = "Never";
      containers = [
        {
          name = "migrate";
          image = "app:1";
        }
      ];
    };
  };
in
{
  testPhasesDefaultIsMain = {
    expr = lib.mapAttrs (_: names) (eval [ { resources.configmaps.c = { }; } ]).phased;
    expected = {
      pre-deploy = [ ];
      main = [ "c" ];
      post-deploy = [ ];
      test = [ ];
      pre-destroy = [ ];
      post-destroy = [ ];
    };
  };

  # Spec: a Job assigned to pre-deploy.
  testPhasesAssignment = {
    expr =
      let
        c = eval [
          {
            resources.jobs.migrate = lib.mkMerge [
              migrateJob
              (nxube.phase "pre-deploy" { weight = -5; })
            ];
            resources.configmaps.settings = { };
            resources.pods.smoke-test = {
              metadata.annotations."nxube.dev/phase" = "test";
              spec.containers = [
                {
                  name = "t";
                  image = "busybox:1.37";
                }
              ];
            };
          }
        ];
      in
      {
        pre = names c.phased.pre-deploy;
        main = names c.phased.main;
        test = names c.phased.test;
        weight = nxube.phases.weightOf (builtins.head c.phased.pre-deploy);
        all = builtins.length c.rendered;
      };
    expected = {
      pre = [ "migrate" ];
      main = [ "settings" ];
      test = [ "smoke-test" ];
      weight = -5;
      all = 3;
    };
  };

  testPhasesHelperAnnotations = {
    expr = nxube.phase "post-deploy" { weight = 10; };
    expected.metadata.annotations = {
      "nxube.dev/phase" = "post-deploy";
      "nxube.dev/weight" = "10";
    };
  };

  testPhasesFromPackage = {
    expr = names (eval [
      {
        instances.app.package = {
          package = {
            name = "app";
            version = "1.0.0";
          };
          resources.jobs.app-migrate = lib.mkMerge [
            migrateJob
            (nxube.phase "pre-deploy" { })
          ];
        };
      }
    ]).phased.pre-deploy;
    expected = [ "app-migrate" ];
  };

  testAssertionsPassing = {
    expr = builtins.length (eval [
      {
        assertions = [
          {
            assertion = true;
            message = "never shown";
          }
        ];
        resources.configmaps.c = { };
      }
    ]).rendered;
    expected = 1;
  };

  testNotesCollected = {
    expr =
      (eval [
        { notes = "Release demo is up."; }
        {
          instances.web.package =
            { instance, ... }:
            {
              package = {
                name = "web";
                version = "1.0.0";
                notes = "Open http://${instance.name}.airgap/";
              };
            };
        }
      ]).notesText;
    expected = "Release demo is up.\n\n== web (web) ==\nOpen http://web.airgap/\n";
  };

  testWarningsListed = {
    expr = (eval [ { warnings = [ "check me" ]; } ]).warnings;
    expected = [ "check me" ];
  };
}
