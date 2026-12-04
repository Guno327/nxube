# A values file as a function; mkForce beats every other definition.
{ lib, release, ... }:
{
  replicas = lib.mkForce 7;
  ingress.host = "${release.name}.airgap";
}
