# Documentation checks (design D19).
{
  pkgs,
  lib,
  src,
}:
let
  python = pkgs.python3.withPackages (ps: [
    ps.mkdocs
    ps.mkdocs-material
    ps.pymdown-extensions
  ]);

  dirsIn = dir: if builtins.pathExists dir then lib.attrNames (lib.filterAttrs (_: t: t == "directory") (builtins.readDir dir)) else [ ];

  # Capabilities = main specs plus the spec deltas of open (unarchived) changes.
  openChanges = lib.filter (c: c != "archive") (dirsIn (src + "/openspec/changes"));
  capabilities = lib.unique (
    dirsIn (src + "/openspec/specs") ++ lib.concatMap (c: dirsIn (src + "/openspec/changes/${c}/specs")) openChanges
  );

  page = builtins.readFile (src + "/docs/capabilities.md");
  headings = map (l: lib.removePrefix "## " l) (lib.filter (lib.hasPrefix "## ") (lib.splitString "\n" page));
  missing = lib.subtractLists headings capabilities;
in
{
  docs-site = pkgs.runCommand "nxube-docs-site" { nativeBuildInputs = [ python ]; } ''
    cp -r ${src} source && chmod -R u+w source && cd source
    mkdocs build --strict --site-dir "$out"
  '';

  docs-capabilities = pkgs.runCommand "nxube-check-docs-capabilities" { } (
    if missing == [ ] then
      ''
        echo "capabilities page lists all ${toString (builtins.length capabilities)} capabilities"
        touch "$out"
      ''
    else
      ''
        echo "docs/capabilities.md is missing a '## <name>' section for: ${lib.concatStringsSep ", " missing}"
        exit 1
      ''
  );
}
