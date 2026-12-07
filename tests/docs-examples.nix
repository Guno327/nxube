# checks.docs-examples (design D19, task 6.4): every file a docs page
# includes with `--8<-- "<file>"` must live under examples/ or template/ and
# must evaluate. A ```nix block on a page may hold only such includes: code
# written into the page is evaluated by nothing, so it is an error (pages
# under docs/reference/generated/ are generated from the library and are not
# scanned). A fragment of a file is included as a section,
# `--8<-- "<file>:<name>"`, between `# --8<-- [start:<name>]` and
# `# --8<-- [end:<name>]` lines in the file; the section must exist.
# Files are checked by kind, from their path:
#   *.sh                      shellcheck
#   flake.nix                 imports, with `inputs` and an `outputs` function
#   */package.nix, packages/  a release with one instance of the package
#   values*.nix               the sibling package.nix with these values
#   any other .nix            a release module: evaluated and rendered
{
  pkgs,
  lib,
  nxube,
  src,
}:
let
  # Values a package needs to evaluate (its required values), by file.
  packageValues = {
    "examples/web-app/package.nix".image = "web-app:1.0.0";
    "examples/secrets/package.nix".databasePasswordFile = "/run/secrets/db";
    "template/packages/hello.nix".message = "Hello";
  };

  allowedDirs = [
    "examples/"
    "template/"
  ];

  # docs/**/*.md, relative to docs/.
  pages =
    let
      walk =
        dir: rel:
        lib.concatLists (
          lib.mapAttrsToList (
            n: t:
            if t == "directory" then
              walk (dir + "/${n}") "${rel}${n}/"
            else
              lib.optional (lib.hasSuffix ".md" n) "${rel}${n}"
          ) (builtins.readDir dir)
        );
    in
    walk (src + "/docs") "";

  linesOf = page: lib.splitString "\n" (builtins.readFile (src + "/docs/${page}"));

  matchInclude = builtins.match "[[:space:]]*-+8<-+[[:space:]]+\"([^\":]+)(:[^\"]*)?\".*";

  # [ { page; file; section; } ] for every snippet line (`--8<-- "file"` or
  # "file:section"; section is null for a whole file or a line range).
  includes = lib.concatMap (
    page:
    lib.concatMap (
      line:
      let
        m = matchInclude line;
        suffix = builtins.elemAt m 1;
      in
      lib.optional (m != null) {
        page = "docs/${page}";
        file = builtins.head m;
        section =
          if suffix != null && builtins.match ":[a-z][-_0-9a-z]*" suffix != null then lib.removePrefix ":" suffix else null;
      }
    ) (linesOf page)
  ) pages;

  # "docs/<page>:<line>" for every ```nix block holding anything but includes.
  inlineBlocks = lib.concatMap (
    page:
    let
      step =
        st: line:
        let
          n = st.n + 1;
        in
        if st.start == null then
          if builtins.match "[[:space:]]*```nix([[:space:]{].*)?" line != null then
            st
            // {
              inherit n;
              start = n;
              ok = true;
              empty = true;
            }
          else
            st // { inherit n; }
        else if builtins.match "[[:space:]]*```[[:space:]]*" line != null then
          st
          // {
            inherit n;
            start = null;
            bad = st.bad ++ lib.optional (!st.ok || st.empty) "docs/${page}:${toString st.start}";
          }
        else if builtins.match "[[:space:]]*" line != null then
          st // { inherit n; }
        else
          st
          // {
            inherit n;
            empty = false;
            ok = st.ok && matchInclude line != null;
          };
    in
    (builtins.foldl' step {
      n = 0;
      start = null;
      ok = true;
      empty = true;
      bad = [ ];
    } (linesOf page)).bad
  ) (lib.filter (p: !lib.hasPrefix "reference/generated/" p) pages);

  byFile = lib.groupBy (i: i.file) includes;
  pagesOf = file: lib.concatMapStringsSep ", " (i: i.page) byFile.${file};

  outside = lib.filter (i: !lib.any (d: lib.hasPrefix d i.file) allowedDirs) includes;
  missing = lib.filter (f: !builtins.pathExists (src + "/${f}")) (builtins.attrNames byFile);

  # Section includes whose file lacks the start or end marker.
  missingSections = lib.filter (
    i:
    i.section != null
    && builtins.pathExists (src + "/${i.file}")
    && !(
      let
        text = builtins.readFile (src + "/${i.file}");
      in
      lib.hasInfix "--8<-- [start:${i.section}]" text && lib.hasInfix "--8<-- [end:${i.section}]" text
    )
  ) includes;

  render =
    modules:
    let
      config = (nxube.evalRelease { inherit modules; }).config;
    in
    builtins.deepSeq [
      config.rendered
      config.namespaceManifest
      config.imageInventory
      config.notesText
    ] true;

  packageRelease = file: values: [
    {
      name = "docs-example";
      instances.example = {
        package = src + "/${file}";
        values = [ (packageValues.${file} or { }) ] ++ values;
      };
    }
  ];

  kindOf =
    file:
    if lib.hasSuffix ".sh" file then
      "shell"
    else if baseNameOf file == "flake.nix" then
      "flake"
    else if baseNameOf file == "package.nix" || lib.hasInfix "/packages/" "/${file}" then
      "package"
    else if lib.hasPrefix "values" (baseNameOf file) && lib.hasSuffix ".nix" file then
      "values"
    else if lib.hasSuffix ".nix" file then
      "release"
    else
      "unknown";

  # Forces the evaluation of one file; true on success.
  evaluate =
    file:
    let
      path = src + "/${file}";
      kind = kindOf file;
    in
    builtins.addErrorContext "while evaluating ${file}, included by ${pagesOf file} (checks.docs-examples)" (
      if kind == "release" then
        # As in mkFlake, the release name defaults to the attribute name.
        render [
          { name = lib.mkDefault (lib.removeSuffix ".nix" (baseNameOf file)); }
          path
        ]
      else if kind == "package" then
        render (packageRelease file [ ])
      else if kind == "values" then
        render (packageRelease "${dirOf file}/package.nix" [ path ])
      else if kind == "flake" then
        let
          f = import path;
        in
        builtins.isAttrs (f.inputs or null) && builtins.isFunction (f.outputs or null)
        || throw "nxube: ${file} is not a flake (needs `inputs` and an `outputs` function)"
      else if kind == "shell" then
        true
      else
        throw "nxube: docs include ${file}, which checks.docs-examples does not know how to check (only .nix and .sh)"
    );

  # Packages before the values and releases that use them, so a broken
  # package is reported as itself (evaluation stops at the first error).
  rank = f: lib.findFirst (i: builtins.elemAt order i == kindOf f) 0 (lib.range 0 (builtins.length order - 1));
  order = [
    "shell"
    "flake"
    "package"
    "values"
    "release"
    "unknown"
  ];
  files = lib.sort (a: b: rank a < rank b || (rank a == rank b && a < b)) (builtins.attrNames byFile);
  shellFiles = lib.filter (f: kindOf f == "shell") files;
in
pkgs.runCommand "nxube-check-docs-examples"
  {
    nativeBuildInputs = [ pkgs.shellcheck ];
    # For tests/unit-style checks of the scanner (tests/default.nix).
    passthru = { inherit includes inlineBlocks missingSections; };
  }
  (
  if outside != [ ] then
    ''
      echo "docs pages may include only files under ${lib.concatStringsSep " or " allowedDirs} (checked examples):"
      ${lib.concatMapStrings (i: "echo ${lib.escapeShellArg "  ${i.page} includes ${i.file}"}\n") outside}
      exit 1
    ''
  else if missing != [ ] then
    ''
      echo "docs pages include files that do not exist (or are not tracked by git):"
      ${lib.concatMapStrings (f: "echo ${lib.escapeShellArg "  ${f} (${pagesOf f})"}\n") missing}
      exit 1
    ''
  else if missingSections != [ ] then
    ''
      echo "docs pages include sections that their files do not mark with \`# --8<-- [start:<name>]\` and \`# --8<-- [end:<name>]\`:"
      ${lib.concatMapStrings (i: "echo ${lib.escapeShellArg "  ${i.page} includes ${i.file}:${i.section}"}\n") missingSections}
      exit 1
    ''
  else if inlineBlocks != [ ] then
    ''
      echo "docs pages have \`\`\`nix blocks with code written into the page, which no check evaluates."
      echo "Move the code into a file under ${lib.concatStringsSep " or " allowedDirs} and include it with"
      echo "--8<-- \"<file>\", or a section of it with --8<-- \"<file>:<name>\":"
      ${lib.concatMapStrings (b: "echo ${lib.escapeShellArg "  ${b}"}\n") inlineBlocks}
      exit 1
    ''
  else
    ''
      # Evaluated: ${lib.concatMapStringsSep " " (f: "${f}=${lib.boolToString (evaluate f)}") files}
      ${lib.optionalString (shellFiles != [ ]) "shellcheck ${lib.concatMapStringsSep " " (f: "${src}/${f}") shellFiles}"}
      {
        echo "checked ${toString (builtins.length files)} files included by docs pages:"
        ${lib.concatMapStrings (f: "echo ${lib.escapeShellArg "  ${f} (${kindOf f})"}\n") files}
      } | tee "$out"
    ''
)
