# Render derivation checks (task 4.2).
{
  pkgs,
  lib,
  nxube,
}:
let
  render =
    name: modules:
    nxube.renderRelease { inherit pkgs; } {
      inherit name;
      config = (nxube.evalRelease { inherit modules; }).config;
    };

  # Strings that YAML 1.1 (kubectl) reads as booleans, numbers or null.
  tricky = render "tricky" [
    {
      name = "tricky";
      namespace = {
        name = "tricky";
        create = true;
      };
      resources.configmaps.values.data = lib.listToAttrs (
        lib.imap0 (i: v: lib.nameValuePair "k${toString i}" v) [
          "yes"
          "on"
          "Off"
          "y"
          "N"
          "12:30"
          "1.0"
          "0777"
          "0x1F"
          "1e3"
          ".inf"
          "~"
          "null"
          "="
          ""
          "- x"
          "a: b"
          "#c"
          "multi\nline"
          "7.4.0"
          "plain"
        ]
      );
      # The same strings as map keys.
      resources.configmaps.keys = {
        metadata.labels.on = "x";
        data = lib.genAttrs [
          "on"
          "no"
          "Yes"
          "y"
          "null"
          "1_000"
          "0x1F"
          "1.5"
        ] (k: "v");
        binaryData."12:30" = "eA==";
      };
      # Characters YAML reads as line breaks (U+0085, U+2028, U+2029) or
      # rejects (U+FFFE, U+FFFF), in values and keys. Nix has no \u escapes.
      resources.configmaps.breaks.data = builtins.fromJSON ''
        {
          "nel": "a\u0085b",
          "ls": "para\u2028    indented",
          "ps": "x\u2029  y",
          "nonchars": "\ufffe\uffff",
          "c1": "\u0080\u009f",
          "\u2028 key": "v",
          "k\u0085": "v",
          "\ufffe": "v"
        }
      '';
      resources.jobs.smoke = lib.mkMerge [
        (nxube.phase "test" { })
        {
          # Integers above 2^53 (doubles lose them) and int64's maximum.
          spec.activeDeadlineSeconds = 9007199254740993;
          spec.template.spec = {
            terminationGracePeriodSeconds = 9223372036854775807;
            restartPolicy = "Never";
            containers = [
              {
                name = "t";
                image = "busybox:1.37";
              }
            ];
          };
        }
      ];
      notes = "Done.";
    }
  ];
  python = pkgs.python3.withPackages (ps: [ ps.pyyaml ]);
in
{
  # YAML output read the way kubectl reads it (go-yaml v2 rules, through the
  # YAML input converter) equals the JSON. PyYAML alone would not do: it reads
  # y, N and 1e3 as strings, where kubectl reads booleans and a number.
  render-yaml11 = pkgs.runCommand "nxube-check-render-yaml11" { nativeBuildInputs = [ python ]; } ''
    for f in all test; do
      python3 -I ${../lib/yaml2json.py} ${tricky}/$f.yaml $f.yaml > $f.kubectl.json
    done
    python3 - ${tricky} <<'PY'
    import json, sys, yaml, pathlib
    out = pathlib.Path(sys.argv[1])
    docs = json.loads(pathlib.Path("all.kubectl.json").read_text())
    items = json.loads((out / "all.json").read_text())["items"]
    assert docs == items, "all.yaml and all.json differ as kubectl reads them:\n%s\n%s" % (docs, items)
    job = json.loads(pathlib.Path("test.kubectl.json").read_text())[0]["spec"]
    assert job["activeDeadlineSeconds"] == 9007199254740993, job
    assert job["template"]["spec"]["terminationGracePeriodSeconds"] == 9223372036854775807, job
    for f in ["pre-deploy", "main", "post-deploy", "test", "pre-destroy", "post-destroy", "namespace"]:
        assert (out / (f + ".yaml")).exists(), f
    kinds = lambda f: [d["kind"] for d in yaml.safe_load_all((out / f).read_text()) if d]
    assert kinds("namespace.yaml") == ["Namespace"], kinds("namespace.yaml")
    assert kinds("all.yaml") == ["Namespace", "ConfigMap", "ConfigMap", "ConfigMap"], kinds("all.yaml")
    # Line-break characters and noncharacters are written escaped, so that
    # no reader folds or rejects them (the reader above folds raw ones too).
    main = (out / "main.yaml").read_text()
    for c in "\u0085\u2028\u2029\ufffe\uffff":
        assert c not in main, "raw U+%04X in main.yaml" % ord(c)
    breaks = [d for d in docs if d["metadata"]["name"] == "breaks"][0]["data"]
    assert breaks["nel"] == "a\u0085b" and breaks["ls"] == "para\u2028    indented", breaks
    assert breaks["\u2028 key"] == "v" and breaks["\ufffe"] == "v", breaks
    assert kinds("test.yaml") == ["Job"], kinds("test.yaml")
    assert (out / "pre-deploy.yaml").read_text() == ""
    assert json.loads((out / "all.json").read_text())["kind"] == "List"
    rel = json.loads((out / "release.json").read_text())
    assert rel["ownsNamespace"] is True and rel["phases"]["test"] == 1, rel
    assert (out / "NOTES.txt").read_text() == "Done.\n"
    print("render output is consistent and YAML 1.1 safe")
    PY
    touch $out
  '';
}
