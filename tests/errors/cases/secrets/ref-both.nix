{ lib, nxube }:
nxube.secretRef { file = "/run/secrets/db"; env = "DB"; }
