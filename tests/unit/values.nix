# Layered value overrides (task 3.2).
{ lib, nxube }:
let
  web = ../fixtures/packages/web.nix;
  render =
    instance:
    (nxube.evalRelease {
      modules = [
        {
          name = "demo";
          namespace = "apps";
        }
      ]
      ++ (if builtins.isList instance then instance else [ { instances.web = instance; } ]);
    }).config.rendered;
  deployment = rendered: lib.findFirst (m: m.kind == "Deployment") null rendered;
  replicas = r: (deployment r).spec.replicas;
  image = r: (builtins.head (deployment r).spec.template.spec.containers).image;
in
{
  # Spec: values/prod.nix sets replicas = 5 on top of the package defaults.
  testValuesEnvironmentOverrideFile = {
    expr = replicas (render {
      package = web;
      values = [
        { image = "i"; }
        ../fixtures/values/prod.nix
      ];
    });
    expected = 5;
  };

  testValuesLayeredFilesFromSeveralModules = {
    expr =
      let
        r = render [
          { instances.web.package = web; }
          { instances.web.values = ../fixtures/values/base.nix; }
          { instances.web.values = ../fixtures/values/prod.nix; }
        ];
      in
      {
        image = image r;
        replicas = replicas r;
        ingress = builtins.length (builtins.filter (m: m.kind == "Ingress") r);
      };
    expected = {
      image = "registry.airgap/web:1.2.0";
      replicas = 5;
      ingress = 1;
    };
  };

  testValuesForceWinsOverEverything = {
    expr = replicas (render {
      package = web;
      values = [
        ../fixtures/values/base.nix
        ../fixtures/values/force.nix
        { replicas = 3; } # normal priority
      ];
    });
    expected = 7;
  };

  testValuesFunctionFileReadsRelease = {
    expr =
      (lib.findFirst (m: m.kind == "Ingress") null (render {
        package = web;
        values = [
          ../fixtures/values/base.nix
          ../fixtures/values/force.nix
          { ingress.enable = true; }
        ];
      })).spec.rules;
    expected = [
      {
        host = "demo.airgap";
        http.paths = [
          {
            path = "/";
            pathType = "Prefix";
            backend.service = {
              name = "web-http";
              port.name = "http";
            };
          }
        ];
      }
    ];
  };

  testValuesMkDefaultLosesToInline = {
    expr = replicas (render {
      package = web;
      values = [
        {
          image = "i";
          replicas = lib.mkDefault 9;
        }
        { replicas = 4; }
      ];
    });
    expected = 4;
  };

  testValuesJSONFile = {
    expr =
      let
        r = render {
          package = web;
          values = ../fixtures/values/staging.json;
        };
      in
      {
        image = image r;
        port = (builtins.head (lib.findFirst (m: m.kind == "Service") null r).spec.ports).port;
      };
    expected = {
      image = "registry.airgap/web:1.3.0-rc1";
      port = 8080;
    };
  };
}
