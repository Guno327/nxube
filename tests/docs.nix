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

  # docs/requirements.txt (Read the Docs) against nixpkgs: `name==version`
  # lines; the name is the nixpkgs attribute in python3Packages.
  requirements = lib.listToAttrs (
    map (
      l:
      let
        m = builtins.match "([A-Za-z0-9_.-]+)==([^ ]+)" l;
      in
      if m == null then
        throw "docs/requirements.txt: expected `name==version', got `${l}'"
      else
        lib.nameValuePair (lib.toLower (builtins.elemAt m 0)) (builtins.elemAt m 1)
    ) (lib.filter (l: l != "" && !lib.hasPrefix "#" l) (map lib.trim (lib.splitString "\n" (builtins.readFile (src + "/docs/requirements.txt")))))
  );
  # Must be pinned: what docs-site builds with, plus the libraries that shape the HTML.
  pinned = [
    "mkdocs"
    "mkdocs-material"
    "pymdown-extensions"
    "markdown"
    "pygments"
  ];
  drift = lib.concatMap (
    name:
    let
      want = pkgs.python3Packages.${name}.version;
    in
    if !(requirements ? ${name}) then
      [ "${name}: not pinned (nixpkgs has ${want})" ]
    else if requirements.${name} != want then
      [ "${name}: ${requirements.${name}} in docs/requirements.txt, ${want} in nixpkgs" ]
    else
      [ ]
  ) pinned;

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

  docs-versions = pkgs.runCommand "nxube-check-docs-versions" { } (
    if drift == [ ] then
      ''
        echo "docs/requirements.txt matches nixpkgs: ${lib.concatMapStringsSep ", " (n: "${n} ${requirements.${n}}") pinned}" | tee "$out"
      ''
    else
      ''
        echo "MkDocs versions drifted between nixpkgs and docs/requirements.txt (Read the Docs):"
        ${lib.concatMapStrings (d: "echo ${lib.escapeShellArg "  ${d}"}
") drift}
        echo "Set docs/requirements.txt to the nixpkgs versions."
        exit 1
      ''
  );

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
