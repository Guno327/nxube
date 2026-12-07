# Pods that roll when a ConfigMap or Secret changes (docs: Writing a package).
{ config, nxube, ... }:
{
  # --8<-- [start:checksum]
  resources.deployments.web.spec.template.metadata.annotations =
    nxube.configChecksum [ config.resources.configmaps.settings config.resources.secrets.db ];
  # --8<-- [end:checksum]

  resources.configmaps.settings.data.LOG_LEVEL = "info";
  resources.secrets.db.stringData.password = nxube.secretRef { file = "/run/secrets/db-password"; };

  resources.deployments.web.spec = {
    selector.matchLabels.app = "web";
    template = {
      metadata.labels.app = "web";
      spec.containers = [
        {
          name = "web";
          image = "shop/web-app:1.0.0";
          envFrom = [
            { configMapRef.name = "settings"; }
            { secretRef.name = "db"; }
          ];
        }
      ];
    };
  };
}
