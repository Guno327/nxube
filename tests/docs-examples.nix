# checks.docs-examples (design D19, task 6.4): every file a docs page
# includes with `--8<-- "<file>"` must live under examples/ or template/ and
# must evaluate. Files are checked by kind, from their path:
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

  # [ { page; file; } ] for every snippet line (`--8<-- "file"` or "file:section").
  includes = lib.concatMap (
    page:
    lib.concatMap (
      line:
      let
        m = builtins.match "[[:space:]]*-+8<-+[[:space:]]+\"([^\":]+)(:[^\"]*)?\".*" line;
      in
      lib.optional (m != null) {
        page = "docs/${page}";
        file = builtins.head m;
      }
    ) (lib.splitString "\n" (builtins.readFile (src + "/docs/${page}")))
  ) pages;

  byFile = lib.groupBy (i: i.file) includes;
  pagesOf = file: lib.concatMapStringsSep ", " (i: i.page) byFile.${file};

  outside = lib.filter (i: !lib.any (d: lib.hasPrefix d i.file) allowedDirs) includes;
  missing = lib.filter (f: !builtins.pathExists (src + "/${f}")) (builtins.attrNames byFile);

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
pkgs.runCommand "nxube-check-docs-examples" { nativeBuildInputs = [ pkgs.shellcheck ]; } (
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
