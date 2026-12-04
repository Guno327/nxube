# Values reference for a package (task 3.8). Pure: returns Markdown text.
{ lib }:
let
  text = d: if d == null then "" else if lib.isString d then d else d.text or (builtins.toJSON d);

  # Inline code, or a fenced block (indented under the list item) when multi-line.
  code =
    s:
    if lib.hasInfix "\n" s then
      "\n\n    ```nix\n${lib.concatMapStrings (l: "    ${l}\n") (lib.splitString "\n" s)}    ```\n"
    else
      "`${s}`";

  # Defaults may be computed from other values; show a marker instead of failing.
  render =
    v:
    let
      r = builtins.tryEval (
        if v ? _type && v._type == "literalExpression" then
          code v.text
        else if v ? _type && v._type == "literalMD" then
          v.text
        else
          code (lib.generators.toPretty { } v)
      );
    in
    if r.success then r.value else "_(computed)_";

  # A space before inline values; code blocks start on their own line.
  value = v: if lib.hasPrefix "\n" v then v else " ${v}";

  entry = prefixLen: o: ''
    ### `${lib.concatStringsSep "." (lib.drop prefixLen o.loc)}`

    ${lib.optionalString (text (o.description or null) != "") "${lib.removeSuffix "\n" (text o.description)}\n\n"}- **Type:** ${o.type}
    - **Default:**${value (if o ? default then render o.default else "_required_")}
    ${lib.optionalString (o ? example) "- **Example:**${value (render o.example)}\n"}'';

  section =
    title: prefixLen: opts:
    let
      docs = lib.filter (o: o.visible && !o.internal && !(o.readOnly or false)) (
        lib.optionAttrSetToDocList opts
      );
    in
    lib.optionalString (docs != [ ]) "## ${title}\n\n${lib.concatMapStringsSep "\n" (entry prefixLen) docs}";
in
{
  # evalRelease: nxube.evalRelease; package: a package module (path, function or attrset).
  valuesDoc =
    evalRelease: package:
    let
      eval =
        (evalRelease {
          modules = [
            {
              name = "docs";
              instances.example = { inherit package; };
            }
          ];
        }).config.instanceEvals.example;
      pkg = eval.config.package;
      # Option locations start with [ "instances" "example" ].
      prefixLen = 2;
    in
    ''
      # Package `${pkg.name}` ${pkg.version}

      ${lib.optionalString (pkg.description != "") "${pkg.description}\n\n"}Defaults computed from the instance or release are shown for an instance
      named `example` in a release named `docs`.

      ${
        section "Values" prefixLen (eval.options.values or { })
      }${
        lib.optionalString (eval.options ? global) "\n${section "Shared values (global)" prefixLen eval.options.global}"
      }'';
}
