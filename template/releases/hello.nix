# A release: package instances with their values, for one cluster.
{
  # The release creates and owns this namespace.
  namespace = {
    name = "hello";
    create = true;
  };

  instances.hello = {
    package = ../packages/hello.nix;
    values.message = "Hello from nxube!";
  };
}
