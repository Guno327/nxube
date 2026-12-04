# Release namespace management (task 3.11).
{ lib, nxube }:
let
  eval =
    modules:
    (nxube.evalRelease {
      modules = [ { name = "demo"; } ] ++ modules;
    }).config;
  owned = {
    namespace = {
      name = "apps";
      create = true;
      labels."pod-security.kubernetes.io/enforce" = "restricted";
      annotations."owner" = "platform";
    };
    resources.configmaps.c = { };
  };
in
{
  testNamespaceStringForm = {
    expr = (builtins.head (eval [ { namespace = "apps"; resources.configmaps.c = { }; } ]).rendered).metadata.namespace;
    expected = "apps";
  };

  testNamespaceNotOwnedByDefault = {
    expr = (eval [ { namespace = "apps"; } ]).namespaceManifest;
    expected = null;
  };

  testNamespaceOwnedManifest = {
    expr = (eval [ owned ]).namespaceManifest;
    expected = {
      apiVersion = "v1";
      kind = "Namespace";
      metadata = {
        name = "apps";
        labels = {
          "app.kubernetes.io/instance" = "demo";
          "app.kubernetes.io/name" = "demo";
          "app.kubernetes.io/managed-by" = "nxube";
          "pod-security.kubernetes.io/enforce" = "restricted";
          "nxube.dev/release" = "demo";
        };
        annotations.owner = "platform";
      };
    };
  };

  # Spec: the Namespace is applied before the phases, so it is in no phase output.
  testNamespaceNotInAnyPhase = {
    expr =
      let
        c = eval [ owned ];
      in
      {
        rendered = map (m: m.kind) c.rendered;
        phased = lib.any (ms: lib.any (m: m.kind == "Namespace") ms) (builtins.attrValues c.phased);
      };
    expected = {
      rendered = [ "ConfigMap" ];
      phased = false;
    };
  };

  # The string form and the attrset form merge.
  testNamespaceMerged = {
    expr = (eval [
      { namespace = "apps"; }
      { namespace.create = true; }
    ]).namespaceManifest.metadata.name;
    expected = "apps";
  };

  testNamespaceReachesPackages = {
    expr =
      (lib.findFirst (m: m.metadata.name == "p") null (eval [
        owned
        {
          instances.p.package =
            { release, ... }:
            {
              package = {
                name = "p";
                version = "1";
              };
              resources.configmaps.p.data.ns = release.namespace;
            };
        }
      ]).rendered).data.ns;
    expected = "apps";
  };

  # Other namespaces can still be ordinary resources.
  testNamespaceOtherNamespaceAsResource = {
    expr = map (m: m.metadata.name) (eval [
      owned
      { resources.namespaces.monitoring = { }; }
    ]).rendered;
    expected = [
      "c"
      "monitoring"
    ];
  };
}
