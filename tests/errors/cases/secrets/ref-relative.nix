{ lib, nxube }:
nxube.secretRef { file = "secrets/db"; }
