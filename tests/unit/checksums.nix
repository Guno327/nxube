# Configuration checksums (task 3.13).
{ lib, nxube }:
let
  render =
    modules:
    (nxube.evalRelease {
      modules = [
        {
          name = "demo";
          namespace = "apps";
          standardLabels = false;
        }
      ] ++ modules;
    }).config.rendered;
  find = kind: r: lib.findFirst (m: m.kind == kind) null r;

  # A Deployment whose pods roll when ConfigMap `settings` or Secret `db` changes.
  app =
    { config, ... }:
    {
      resources.deployments.web.spec = {
        selector.matchLabels.app = "web";
        template = {
          metadata = {
            labels.app = "web";
            annotations = nxube.configChecksum [
              config.resources.configmaps.settings
              config.resources.secrets.db
            ];
          };
          spec.containers = [
            {
              name = "web";
              image = "web:1";
            }
          ];
        };
      };
    };
  settings = data: { resources.configmaps.settings = { inherit data; }; };
  db = file: { resources.secrets.db.stringData.password = nxube.secretRef { inherit file; }; };
  deployment = modules: find "Deployment" (render ([ app ] ++ modules));
  checksum = d: d.spec.template.metadata.annotations."nxube.dev/config-checksum";
  withoutChecksum =
    d:
    lib.recursiveUpdate d {
      spec.template.metadata.annotations."nxube.dev/config-checksum" = null;
    };

  base = deployment [
    (settings { LOG_LEVEL = "info"; })
    (db "/run/secrets/db")
  ];
  changedConfig = deployment [
    (settings { LOG_LEVEL = "debug"; })
    (db "/run/secrets/db")
  ];
  changedRef = deployment [
    (settings { LOG_LEVEL = "info"; })
    (db "/run/secrets/db-v2")
  ];
in
{
  # Spec: a ConfigMap content change changes the pod-template annotation and
  # nothing else in the Deployment.
  testChecksumChangesWithConfig = {
    expr = {
      annotationChanged = checksum base != checksum changedConfig;
      restEqual = withoutChecksum base == withoutChecksum changedConfig;
    };
    expected = {
      annotationChanged = true;
      restEqual = true;
    };
  };

  testChecksumStable = {
    expr =
      checksum base == checksum (deployment [
        (db "/run/secrets/db")
        (settings { LOG_LEVEL = "info"; })
      ]);
    expected = true;
  };

  # Spec: the secret reference (not its value) feeds the hash.
  testChecksumCoversSecretReference = {
    expr = checksum base != checksum changedRef;
    expected = true;
  };

  testChecksumHashesPlaceholderNotValue = {
    expr =
      (nxube.configChecksum {
        kind = "Secret";
        metadata.name = "db";
        stringData.password = nxube.secretRef { file = "/run/secrets/db"; };
      })."nxube.dev/config-checksum";
    expected = builtins.hashString "sha256" (
      builtins.toJSON [
        {
          kind = "Secret";
          name = "db";
          data = null;
          binaryData = null;
          stringData.password = "nxube-secret:v1:eyJmaWxlIjoiL3J1bi9zZWNyZXRzL2RiIn0=";
        }
      ]
    );
  };

  # Labels and annotations of the ConfigMap do not roll the pods.
  testChecksumIgnoresMetadata = {
    expr =
      checksum base == checksum (deployment [
        (settings { LOG_LEVEL = "info"; })
        { resources.configmaps.settings.metadata.labels.extra = "x"; }
        (db "/run/secrets/db")
      ]);
    expected = true;
  };
}
