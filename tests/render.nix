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
    assert kinds("all.yaml") == ["Namespace", "ConfigMap", "ConfigMap"], kinds("all.yaml")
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
