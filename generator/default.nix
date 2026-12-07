# Maintainer tooling: schema generation (design D2, task 2.2).
{ pkgs, lib }:
let
  sources = import ./sources.nix;

  swagger =
    minor:
    let
      s = sources.${minor};
    in
    pkgs.fetchurl {
      name = "kubernetes-${s.version}-swagger.json";
      url = "https://raw.githubusercontent.com/kubernetes/kubernetes/${s.version}/api/openapi-spec/swagger.json";
      inherit (s) hash;
    };

  # Generated schema tree for one minor, as a store path.
  schemasFor =
    minor:
    let
      s = sources.${minor};
      src = swagger minor;
    in
    pkgs.runCommand "nxube-schemas-k8s-${minor}" { nativeBuildInputs = [ pkgs.python3 ]; } ''
      python3 -I ${./gen_schemas.py} ${src} "$out" ${s.version} ${src.url}
    '';

  generated = lib.mapAttrs (minor: _: schemasFor minor) sources;

  # nix run .#crd2nix -- <crds.yaml> [out.nix]
  crd2nix = pkgs.writeShellApplication {
    name = "crd2nix";
    runtimeInputs = [
      (pkgs.python3.withPackages (ps: [ ps.pyyaml ]))
      pkgs.coreutils
    ];
    text = ''
      if [ $# -lt 1 ] || [ $# -gt 2 ]; then
        echo "usage: crd2nix <crds.yaml> [out.nix]   (writes to stdout without out.nix)" >&2
        exit 2
      fi
      tmp=$(mktemp)
      trap 'rm -f "$tmp"' EXIT
      # Read the YAML as kubectl and lib.importYAML do.
      python3 -I ${../lib/yaml2json.py} "$1" "$1" > "$tmp"
      if [ $# -eq 2 ]; then
        python3 -I ${./crd2nix.py} "$tmp" "$(basename "$1")" > "$2"
        echo "wrote $2" >&2
      else
        python3 -I ${./crd2nix.py} "$tmp" "$(basename "$1")"
      fi
    '';
  };
in
{
  inherit generated crd2nix;

  # nix run .#generate-schemas -- <minor>
  app = pkgs.writeShellApplication {
    name = "generate-schemas";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      if [ $# -ne 1 ]; then
        echo "usage: generate-schemas <minor>   (one of: ${lib.concatStringsSep " " (lib.attrNames sources)})" >&2
        exit 2
      fi
      if [ ! -f flake.nix ] || [ ! -d generator ]; then
        echo "generate-schemas: run this from the nxube repository root" >&2
        exit 2
      fi
      case "$1" in
      ${lib.concatStrings (
        lib.mapAttrsToList (minor: drv: ''
          ${minor}) src=${drv} ;;
        '') generated
      )}
        *) echo "generate-schemas: unknown minor '$1' (add it to generator/sources.nix)" >&2; exit 2 ;;
      esac
      dest="schemas/k8s-$1"
      rm -rf "$dest"
      mkdir -p schemas
      cp -r "$src" "$dest"
      chmod -R u+w "$dest"
      echo "wrote $dest ($(find "$dest/defs" -name '*.json' | wc -l) definitions, $(grep -c '"plural"' "$dest/kinds.json") kinds)"
    '';
  };
}
