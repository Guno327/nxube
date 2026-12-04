{ lib, nxube }:
nxube.crd.fromNix { kind = "ConfigMap"; metadata.name = "oops"; }
