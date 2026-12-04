# A release: package instances with their values, for one cluster.
{
  namespace = "hello";

  instances.hello = {
    package = ../packages/hello.nix;
    values.message = "Hello from nxube!";
  };
}
