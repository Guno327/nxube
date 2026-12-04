{ lib, nxube }:
nxube.secretRef { file = ./_release.nix; }
