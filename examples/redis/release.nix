# Example release: one instance of the redis package (docs: Writing a package).
{
  name = "cache";
  namespace = "data";

  instances.cache = {
    package = ./package.nix;
    values.persistence.size = "5Gi";
  };
}
