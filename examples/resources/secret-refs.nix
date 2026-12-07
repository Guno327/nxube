# Secrets read when the release is applied, not stored in Nix (docs: Writing a package).
{ nxube, ... }:
{
  resources.secrets.db.stringData.password = nxube.secretRef { file = "/run/secrets/db-password"; };
  resources.secrets.api.stringData.token = nxube.secretRef { env = "API_TOKEN"; };
}
