# Package dependencies and shared values (task 3.3).
{ lib, nxube }:
let
  app = ../fixtures/packages/app.nix;
  render =
    modules:
    (nxube.evalRelease {
      modules = [
        {
          name = "demo";
          namespace = "apps";
        }
      ] ++ modules;
    }).config.rendered;
  find = kind: lib.findFirst (m: m.kind == kind) null;
  redis = r: find "StatefulSet" r;
  redisSize = r: (builtins.head (redis r).spec.volumeClaimTemplates).spec.resources.requests.storage;
  # Declares no global itself; its redis dependency declares imageRegistry.
  noGlobalParent =
    { config, lib, ... }:
    {
      options.values.redis.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
      };
      config = {
        package = {
          name = "site";
          version = "1.0.0";
        };
        dependencies.redis = {
          package = ../fixtures/packages/redis.nix;
          inherit (config.values.redis) enable;
        };
        resources.configmaps.site.data.a = "b";
      };
    };
  redisImage = r: (builtins.head (redis r).spec.template.spec.containers).image;
in
{
  testDependencyRenderedWithDerivedName = {
    expr = map (m: "${m.kind}/${m.metadata.namespace}/${m.metadata.name}") (render [
      { instances.app.package = app; }
    ]);
    expected = [
      "ConfigMap/apps/app"
      "StatefulSet/apps/app-redis"
    ];
  };

  # Spec: parent sets redis.values.persistence.size = "8Gi".
  testDependencyParentSetsValues = {
    expr = redisSize (render [ { instances.app.package = app; } ]);
    expected = "8Gi";
  };

  testDependencyValuePassThroughFromRelease = {
    expr = redisSize (render [
      {
        instances.app = {
          package = app;
          values.redis.size = "20Gi";
        };
      }
    ]);
    expected = "20Gi";
  };

  # Spec: redis.enable = false renders nothing from redis.
  testDependencyDisabled = {
    expr = map (m: m.kind) (render [
      {
        instances.app = {
          package = app;
          values.redis.enable = false;
        };
      }
    ]);
    expected = [ "ConfigMap" ];
  };

  testDependencyNamespaceFollowsParent = {
    expr = (redis (render [
      {
        instances.app = {
          package = app;
          namespace = "backend";
        };
      }
    ])).metadata.namespace;
    expected = "backend";
  };

  # Spec: global.imageRegistry reaches every package that declares it,
  # including dependencies.
  testGlobalSharedWithPackageAndDependency = {
    expr =
      let
        r = render [
          {
            global.imageRegistry = "registry.airgap";
            instances.app.package = app;
          }
        ];
      in
      {
        app = (find "ConfigMap" r).data.image;
        redis = redisImage r;
      };
    expected = {
      app = "registry.airgap/app:2.0.0";
      redis = "registry.airgap/redis:7.4";
    };
  };

  # A package that does not declare a global key does not receive it.
  testGlobalOnlyForDeclaringPackages = {
    expr = builtins.length (render [
      {
        global.imageRegistry = "registry.airgap";
        instances.app.package = app;
        instances.web = {
          package = ../fixtures/packages/web.nix;
          values.image = "nginx:1.29";
        };
      }
    ]);
    expected = 5;
  };

  # A global stays valid when the only package declaring it is switched off:
  # a disabled instance (and its dependencies), or a disabled dependency.
  testGlobalDeclaredByDisabledInstance = {
    expr = render [
      {
        global.imageRegistry = "registry.airgap";
        instances.app = {
          package = app;
          enable = false;
        };
      }
    ];
    expected = [ ];
  };

  testGlobalDeclaredByDependencyOfDisabledInstance = {
    expr = render [
      {
        global.imageRegistry = "registry.airgap";
        instances.site = {
          package = noGlobalParent;
          enable = false;
        };
      }
    ];
    expected = [ ];
  };

  testGlobalDeclaredByDisabledDependency = {
    expr = map (m: m.kind) (render [
      {
        global.imageRegistry = "registry.airgap";
        instances.site = {
          package = noGlobalParent;
          values.redis.enable = false;
        };
      }
    ]);
    expected = [ "ConfigMap" ];
  };

  # A disabled instance whose dependencies need a value it lacks still
  # contributes the globals it declares itself.
  testGlobalDeclaredByDisabledInstanceMissingValues = {
    expr = render [
      {
        global.imageRegistry = "registry.airgap";
        instances.c = {
          package =
            { config, lib, ... }:
            {
              options.values.cache = lib.mkOption { type = lib.types.bool; };
              options.global.imageRegistry = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
              };
              config = {
                package = {
                  name = "c";
                  version = "1.0.0";
                };
                dependencies.redis = {
                  package = ../fixtures/packages/redis.nix;
                  enable = config.values.cache;
                };
              };
            };
          enable = false;
        };
      }
    ];
    expected = [ ];
  };

  testGlobalDefaultWhenUnset = {
    expr = redisImage (render [ { instances.app.package = app; } ]);
    expected = "redis:7.4";
  };
}
