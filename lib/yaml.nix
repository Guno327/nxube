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
        yq eval-all -o=json -I=0 '[.] | map(select(. != null))' ${path} > "$out"
      '';

  # List of documents in a YAML file (IFD).
  importYAML = path: builtins.fromJSON (builtins.readFile (yamlToJSON path));
}
