# A package that declares the Kubernetes versions it supports (docs: Writing a
# package). The package is written inline here; it is usually a file.
{
  name = "demo";

  instances.app.package = {
    package.name = "app";
    package.version = "1.0.0";
    # --8<-- [start:versions]
    package.kubernetesVersions = { min = "1.30"; max = "1.36"; };
    # --8<-- [end:versions]
  };
}
