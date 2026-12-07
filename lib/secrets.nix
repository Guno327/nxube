# Deploy-time secret references (design D7, task 3.7).
#
#   resources.secrets.db.data.password = nxube.secretRef { file = "/run/secrets/db"; };
#   resources.secrets.db.stringData.token = nxube.secretRef { env = "API_TOKEN"; };
#
# A reference renders as `nxube-secret:v1:<base64 of its JSON>`, so the Nix
# store only ever holds the reference. The deploy app replaces placeholders in
# a private temporary copy: base64 of the contents under `data`, the contents
# as-is under `stringData`. An unresolved placeholder under `data` is not valid
# base64, so applying it by accident fails; `stringData` accepts any string, so
# a Secret whose references are all under `stringData` applies with the
# placeholders as its values.
{ lib }:
rec {
  prefix = "nxube-secret:v1:";

  # Base64 (RFC 4648, with padding) of a printable-ASCII string, in pure Nix.
  toBase64 =
    s:
    let
      alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
      printable = lib.stringToCharacters " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~";
      codes = lib.listToAttrs (lib.imap0 (i: c: lib.nameValuePair c (i + 32)) printable);
      bytes = map (
        c: codes.${c} or (throw "nxube: secret reference contains a non-printable or non-ASCII character")
      ) (lib.stringToCharacters s);
      len = builtins.length bytes;
      at = i: if i < len then builtins.elemAt bytes i else 0;
      char = n: builtins.substring (lib.mod n 64) 1 alphabet;
      group =
        g:
        let
          i = g * 3;
          n = at i * 65536 + at (i + 1) * 256 + at (i + 2);
          left = len - i;
        in
        char (n / 262144)
        + char (n / 4096)
        + (if left > 1 then char (n / 64) else "=")
        + (if left > 2 then char n else "=");
    in
    lib.concatMapStrings group (lib.range 0 ((len + 2) / 3 - 1));

  secretRef =
    ref:
    let
      keys = builtins.attrNames ref;
      bad = msg: throw "nxube: secretRef ${msg}";
      valid =
        if keys == [ "file" ] then
          if builtins.isPath ref.file then
            bad "{ file = ${toString ref.file}; }: give the path as a string; a Nix path would copy the secret into the store"
          else if !(lib.isString ref.file && lib.hasPrefix "/" ref.file) then
            bad "{ file = ...; }: expected an absolute path string, e.g. \"/run/secrets/db\""
          else
            ref
        else if keys == [ "env" ] then
          if lib.isString ref.env && builtins.match "[A-Za-z_][A-Za-z0-9_]*" ref.env != null then
            ref
          else
            bad "{ env = ...; }: expected an environment variable name"
        else
          bad "expects exactly one of { file = \"/abs/path\"; } or { env = \"NAME\"; } (got: ${lib.concatStringsSep ", " keys})";
    in
    prefix + toBase64 (builtins.toJSON valid);

  isPlaceholder = v: lib.isString v && lib.hasPrefix prefix v;

  # Keys of a Secret's data/stringData holding literal values (not references).
  literalKeys =
    m:
    lib.optionals (m.kind == "Secret" && m.apiVersion == "v1") (
      lib.concatMap (
        field:
        map (k: "${field}.${k}") (
          builtins.attrNames (lib.filterAttrs (_: v: !isPlaceholder v) (m.${field} or { }))
        )
      ) [ "data" "stringData" ]
    );
}
