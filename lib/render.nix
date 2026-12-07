# Render an evaluated release to files (design D5, task 4.2).
#
#   <phase>.yaml   one multi-document YAML stream per phase (empty if none)
#   namespace.yaml the owned Namespace (namespace.create), applied first
#   all.yaml       namespace + pre-deploy + main + post-deploy: what
#   all.json       `kubectl apply -f` should create (JSON: a v1 List)
#   NOTES.txt      notes of the release and its instances
#   images.txt     image inventory: every image, sorted, one per line
#   registries.txt registry hosts of those images
#   release.json   name, namespace, context and resource counts, for the apps
#
# builtins.toJSON sorts keys, and yq keeps that order, so output is
# byte-for-byte reproducible.
{
  lib,
  pkgs,
  phases,
  apps,
}:
{ name, config }:
let
  ns = lib.optional (config.namespaceManifest != null) config.namespaceManifest;
  deployable = ns ++ config.phased.pre-deploy ++ config.phased.main ++ config.phased.post-deploy;
  files =
    lib.mapAttrs' (p: ms: lib.nameValuePair "${p}.yaml" ms) config.phased
    // {
      "namespace.yaml" = ns;
      "all.yaml" = deployable;
    };
  release = {
    inherit (config) name;
    namespace = config.namespace.name;
    ownsNamespace = config.namespace.create;
    inherit (config.profile) context;
    kubernetesVersion = config.profile.kubernetesVersion;
    inherit (config.deploy) timeout;
    # Apply order of kinds (unknown kinds sit between kindOrder and the
    # webhooks); destroy deletes in reverse.
    kindOrder = phases.kindOrder;
    lastKinds = phases.lastKinds;
    phases = lib.mapAttrs (_: builtins.length) config.phased;
  };
in
let
  drv = pkgs.runCommand "nxube-release-${name}"
  {
    nativeBuildInputs = [
      pkgs.yq-go
      pkgs.jq
    ];
    yamlInputs = builtins.toJSON files;
    allJSON = builtins.toJSON {
      apiVersion = "v1";
      kind = "List";
      items = deployable;
    };
    releaseJSON = builtins.toJSON release;
    notes = config.notesText;
    imagesTxt = lib.concatMapStrings (i: "${i}\n") config.imageInventory.images;
    registriesTxt = lib.concatMapStrings (r: "${r}\n") config.imageInventory.registries;
    passAsFile = [
      "imagesTxt"
      "registriesTxt"
      "yamlInputs"
      "allJSON"
      "releaseJSON"
      "notes"
    ];
    # `nix run .#<release>.deploy` resolves through these.
    passthru = {
      inherit config;
      inherit (config) rendered phased namespaceManifest;
    }
    // apps.forRelease {
      inherit name;
      render = drv;
    };
  }
  ''
    # yq writes YAML 1.2, but kubectl reads YAML 1.1 (go-yaml v2), where
    # yes/no/on/off/y/n are booleans and 12:30 is a base-60 number. Quote
    # strings that YAML 1.1 would read as something else, map keys included
    # (`...` visits keys, `..` does not). The JSON is parsed as YAML, not
    # with -p json, which reads numbers as floats and so rounds integers
    # above 2^53; `style = ""` then drops the JSON's quotes and flow style.
    # jq writes U+0085, U+2028 and U+2029 raw, which YAML reads as line
    # breaks, and U+FFFE/U+FFFF, which YAML rejects: escape them first
    # (outside strings jq's JSON is ASCII, so only strings are touched).
    escape='s/\xc2\x85/\\u0085/g; s/\xe2\x80\xa8/\\u2028/g; s/\xe2\x80\xa9/\\u2029/g; s/\xef\xbf\xbe/\\ufffe/g; s/\xef\xbf\xbf/\\uffff/g'
    quote='(... | select(tag == "!!str" and test("^(y|Y|yes|Yes|YES|n|N|no|No|NO|true|True|TRUE|false|False|FALSE|on|On|ON|off|Off|OFF|=|~|null|Null|NULL|[-+]?\.(inf|Inf|INF|nan|NaN|NAN)|[-+]?[0-9][0-9_]*(:[0-5]?[0-9])+(\.[0-9_]*)?|[-+]?(0b[01_]+|0[0-7_]+|0x[0-9a-fA-F_]+|[0-9][0-9_]*(\.[0-9_]*)?([eE][-+]?[0-9]+)?|\.[0-9_]+([eE][-+]?[0-9]+)?))$"))) style = "double"'
    mkdir -p "$out"
    for f in $(jq -r 'keys[]' "$yamlInputsPath"); do
      jq --arg f "$f" '.[$f]' "$yamlInputsPath" | LC_ALL=C sed -e "$escape" | yq -p yaml -o yaml '... style = "" | '"$quote"' | .[] | split_doc' > "$out/$f"
    done
    jq . "$allJSONPath" > "$out/all.json"
    jq . "$releaseJSONPath" > "$out/release.json"
    cp "$notesPath" "$out/NOTES.txt"
    cp "$imagesTxtPath" "$out/images.txt"
    cp "$registriesTxtPath" "$out/registries.txt"
  ''
;
in
drv
