# YAML input (design D3). Nix cannot parse YAML, so YAML is converted to JSON
# by yq-go in a derivation and read back: import-from-derivation (IFD).
# Not usable with --no-allow-import-from-derivation.
{ lib, pkgs }:
rec {
  # Build-time conversion: a store path holding a JSON array of the file's
  # non-empty documents. No IFD by itself.
  yamlToJSON =
    path:
    pkgs.runCommand "${lib.removeSuffix ".yml" (lib.removeSuffix ".yaml" (baseNameOf path))}.json"
      { nativeBuildInputs = [ pkgs.yq-go ]; }
      ''
        yq eval-all --yaml-fix-merge-anchor-to-spec -o=json -I=0 '[.] | map(select(. != null))' ${path} > "$out"
      '';

  # List of documents in a YAML file (IFD). When IFD is disabled, Nix reports
  # that it cannot build the conversion; the context frame names the file and
  # the IFD-free alternatives.
  importYAML =
    path:
    builtins.addErrorContext
      "while importing YAML file `${toString path}' with import-from-derivation; without IFD (e.g. nix flake check --no-allow-import-from-derivation), vendor CRDs as Nix with `nix run <nxube>#crd2nix', and write values and manifests as .nix or .json files"
      (builtins.fromJSON (builtins.readFile (yamlToJSON path)));
}
