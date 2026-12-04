{ lib, nxube }:
import ./_release.nix { inherit lib nxube; } [
  { resources."certificates.cert-manager.io".web-tls.spec = { secretName = "s"; issuerRef.name = "ca"; dnsName = "typo"; }; }
]
