# Packages and instances (task 3.1).
{ lib, nxube }:
let
  web = ../fixtures/packages/web.nix;
  eval =
    modules:
    (nxube.evalRelease {
      modules = [
        {
          name = "demo";
          namespace = "apps";
        }
      ] ++ modules;
    }).config.rendered;
  find = kind: name: lib.findFirst (m: m.kind == kind && m.metadata.name == name) null;
  deployment = rendered: find "Deployment" "web" rendered;
in
{
  testPackageDefaultValue = {
    expr = (deployment (eval [ { instances.web = { package = web; values.image = "nginx:1.29"; }; } ])).spec.replicas;
    expected = 1;
  };

  testPackageInlineValue = {
    expr = (deployment (eval [
      {
        instances.web = {
          package = web;
          values = {
            image = "nginx:1.29";
            replicas = 3;
          };
        };
      }
    ])).spec.replicas;
    expected = 3;
  };

  testPackageRendersIdentityAndNamespace = {
    expr =
      let
        d = deployment (eval [ { instances.web = { package = web; values.image = "nginx:1.29"; }; } ]);
      in
      {
        inherit (d) apiVersion kind;
        inherit (d.metadata) name namespace;
        image = (builtins.head d.spec.template.spec.containers).image;
      };
    expected = {
      apiVersion = "apps/v1";
      kind = "Deployment";
      name = "web";
      namespace = "apps";
      image = "nginx:1.29";
    };
  };

  testPackageInstanceNamespace = {
    expr = (deployment (eval [
      {
        instances.web = {
          package = web;
          namespace = "frontend";
          values.image = "nginx:1.29";
        };
      }
    ])).metadata.namespace;
    expected = "frontend";
  };

  testPackageReadsReleaseAndInstance = {
    expr = (find "ConfigMap" "web-info" (eval [ { instances.web = { package = web; values.image = "i"; }; } ])).data;
    expected = {
      release = "demo";
      kubernetesMinor = "1.36";
      instance = "web";
      namespace = "apps";
    };
  };

  testPackageConditionalResourceOff = {
    expr = builtins.filter (m: m.kind == "Ingress") (eval [ { instances.web = { package = web; values.image = "i"; }; } ]);
    expected = [ ];
  };

  testPackageConditionalResourceOn = {
    expr = map (m: (builtins.head m.spec.rules).host) (
      builtins.filter (m: m.kind == "Ingress") (eval [
        {
          instances.web = {
            package = web;
            values = {
              image = "i";
              ingress.enable = true;
            };
          };
        }
      ])
    );
    expected = [ "web.airgap" ];
  };

  testPackageIteratesOverValue = {
    expr = map (m: m.metadata.name) (
      builtins.filter (m: m.kind == "Service") (eval [
        {
          instances.web = {
            package = web;
            values = {
              image = "i";
              ports = {
                http = 80;
                https = 443;
                metrics = 9090;
              };
            };
          };
        }
      ])
    );
    expected = [
      "web-http"
      "web-https"
      "web-metrics"
    ];
  };

  testPackageSharedHelpers = {
    expr = (builtins.head (deployment (eval [ { instances.web = { package = web; values.image = "i"; }; } ])).spec.template.spec.containers).ports;
    expected = [
      {
        name = "http";
        containerPort = 80;
      }
    ];
  };

  # A package distributed as a flake output is just a module value.
  testPackageFromAnotherFlake = {
    expr =
      let
        otherFlake.nxubePackages.web = import web;
      in
      (deployment (eval [ { instances.web = { package = otherFlake.nxubePackages.web; values.image = "i"; }; } ])).kind;
    expected = "Deployment";
  };

  testPackageDisabledInstance = {
    expr = eval [
      {
        instances.web = {
          package = web;
          enable = false;
        };
      }
    ];
    expected = [ ];
  };

  testPackageWithReleaseResources = {
    expr = map (m: m.kind) (eval [
      {
        resources.namespaces.apps = { };
        instances.web = { package = web; values.image = "i"; };
      }
    ]);
    expected = [
      "Namespace"
      "ConfigMap"
      "Service"
      "Deployment"
    ];
  };

  testPackageMetadataAvailable = {
    expr =
      (nxube.evalRelease {
        modules = [
          {
            name = "demo";
            instances.web = { package = web; values.image = "i"; };
          }
        ];
      }).config.instanceEvals.web.config.package;
    expected = {
      name = "web";
      version = "1.2.0";
      description = "A minimal web server";
      kubernetesVersions = {
        min = null;
        max = null;
      };
      notes = "";
      standardLabels = true;
    };
  };

  # Regression: a package that declares no values (the default `values = { }`
  # must not be passed to it).
  testPackageWithoutValues = {
    expr = map (m: m.metadata.name) (eval [
      {
        instances.plain.package = {
          package = {
            name = "plain";
            version = "0.1.0";
          };
          resources.configmaps.plain.data.a = "1";
        };
      }
    ]);
    expected = [ "plain" ];
  };
}
