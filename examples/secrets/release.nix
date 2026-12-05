# Example release: the api package with deploy-time secrets (docs: Secrets).
{
  name = "api";
  namespace = {
    name = "api";
    create = true;
  };

  # A Secret with a literal value fails evaluation instead of warning.
  secrets.literal = "error";

  instances.api = {
    package = ./package.nix;
    values.databasePasswordFile = "/run/secrets/api-db-password";
  };
}
