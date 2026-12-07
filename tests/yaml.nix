# YAML input tests (task 2.6).
#
# `yaml-fixtures` (a normal check, no IFD): the YAML -> JSON conversion of the
# CRD fixture equals the committed JSON fixture.
#
# `ifd` (legacyPackages.<system>.ifdChecks, NOT in `checks`): end-to-end use of
# lib.crd.fromYAML, which needs import-from-derivation. Kept out of `checks` so
# `nix flake check --no-allow-import-from-derivation` works. Run with
# `nix build .#ifdChecks.crd-from-yaml`.
{
  pkgs,
  lib,
  nxube,
  src,
}:
let
  yaml = import ../lib/yaml.nix { inherit lib pkgs; };
  inherit (import ../generator { inherit pkgs lib; }) crd2nix;
  fixture = "${src}/tests/fixtures/crds/cert-manager-certificate";
in
{
  # Task 2.7: crd2nix reproduces the committed vendored fixture byte for byte.
  checks.crd2nix-fixture = pkgs.runCommand "nxube-check-crd2nix-fixture" { } ''
    ${lib.getExe crd2nix} ${fixture}.yaml > out.nix
    if ! cmp -s out.nix ${fixture}.nix; then
      echo "cert-manager-certificate.nix is stale: rerun nix run .#crd2nix"
      diff out.nix ${fixture}.nix | head
      exit 1
    fi
    echo "crd2nix output matches the committed fixture" | tee "$out"
  '';

  # Task 2.7: printer edge cases. The Nix output, evaluated by nix-instantiate
  # in the sandbox, must equal the YAML input conversion's JSON (yamlToJSON)
  # for the same CRD documents.
  checks.crd2nix-escaping =
    pkgs.runCommand "nxube-check-crd2nix-escaping"
      {
        nativeBuildInputs = [
          pkgs.nix
          pkgs.jq
        ];
      }
      ''
        export NIX_STATE_DIR=$PWD/nix NIX_STORE_DIR=$PWD/store NIX_LOG_DIR=$PWD/log HOME=$PWD
        nix-store --init
        f=${src}/tests/fixtures/crds/tricky.yaml
        ${lib.getExe crd2nix} "$f" > tricky.nix
        nix-instantiate --eval --strict --json --readonly-mode tricky.nix | jq -S . > from-nix.json
        jq -S 'map(select(.kind == "CustomResourceDefinition"))' ${yaml.yamlToJSON "${src}/tests/fixtures/crds/tricky.yaml"} > from-yaml.json
        if ! cmp -s from-nix.json from-yaml.json; then
          echo "crd2nix output differs from the YAML source:"
          diff from-nix.json from-yaml.json
          exit 1
        fi
        merged=$(jq -cS '.[0].spec.versions[0].schema.openAPIV3Schema.properties.spec.properties.merged' from-nix.json)
        if [ "$merged" != '{"default":"b","description":"own","type":"string"}' ]; then
          echo "crd2nix resolved the merge key against the YAML spec: $merged"
          exit 1
        fi
        echo "crd2nix escaping round-trips" | tee "$out"
      '';

  # A `kind: List` of CRDs (kubectl's output) yields its items; an empty
  # List (null `items`) yields nothing.
  checks.crd2nix-list =
    pkgs.runCommand "nxube-check-crd2nix-list"
      {
        nativeBuildInputs = [
          pkgs.nix
          pkgs.jq
          pkgs.yq-go
        ];
      }
      ''
        export NIX_STATE_DIR=$PWD/nix NIX_STORE_DIR=$PWD/store NIX_LOG_DIR=$PWD/log HOME=$PWD
        nix-store --init
        f=${src}/tests/fixtures/crds/widget-list.yaml
        ${lib.getExe crd2nix} "$f" > list.nix
        nix-instantiate --eval --strict --json --readonly-mode list.nix | jq -S . > from-nix.json
        yq eval-all -o=json '[.] | map(.items // []) | flatten(1)' "$f" | jq -S . > from-yaml.json
        if ! cmp -s from-nix.json from-yaml.json; then
          echo "crd2nix output differs from the List's items:"
          diff from-nix.json from-yaml.json
          exit 1
        fi
        echo "crd2nix unpacks a List of CRDs" | tee "$out"
      '';

  checks.yaml-fixtures = pkgs.runCommand "nxube-check-yaml-fixtures" { nativeBuildInputs = [ pkgs.jq ]; } ''
    jq -S '.[0]' ${yaml.yamlToJSON "${fixture}.yaml"} > from-yaml.json
    jq -S . ${fixture}.json > committed.json
    if ! cmp -s from-yaml.json committed.json; then
      echo "cert-manager-certificate.yaml and .json differ:"; diff from-yaml.json committed.json | head -20; exit 1
    fi
    echo "YAML fixture converts to the committed JSON" | tee "$out"
  '';

  # Merge keys (`<<: *anchor`) follow the YAML spec: keys written in the
  # mapping win over the anchor's, before or after `<<`.
  checks.yaml-merge-keys = pkgs.runCommand "nxube-check-yaml-merge-keys" { nativeBuildInputs = [ pkgs.jq ]; } ''
    merged=$(jq -cS '.[0].spec.versions[0].schema.openAPIV3Schema.properties.spec.properties.merged' ${yaml.yamlToJSON "${src}/tests/fixtures/crds/tricky.yaml"})
    if [ "$merged" != '{"default":"b","description":"own","type":"string"}' ]; then
      echo "merge key resolved against the YAML spec: $merged"; exit 1
    fi
    echo "YAML merge keys follow the spec" | tee "$out"
  '';

  # YAML inputs are read the way kubectl reads them (go-yaml v2): octal,
  # YAML 1.1 booleans, quoted scalars as strings, map keys converted to
  # strings. The committed JSON is kubectl's reading, except that merge keys
  # follow the spec (merge.before).
  checks.yaml-kubectl-rules = pkgs.runCommand "nxube-check-yaml-kubectl-rules" { nativeBuildInputs = [ pkgs.jq ]; } ''
    jq -S . ${yaml.yamlToJSON "${src}/tests/fixtures/yaml/kubectl-rules.yaml"} > got.json
    jq -S . ${src}/tests/fixtures/yaml/kubectl-rules.json > want.json
    if ! cmp -s got.json want.json; then
      echo "kubectl-rules.yaml is not read as kubectl reads it:"; diff got.json want.json; exit 1
    fi
    echo "YAML inputs are read as kubectl reads them" | tee "$out"
  '';

  # Conversion limits: an integer outside int64 and a bad explicit tag fail
  # with a message naming the file and line; 5000 levels of nesting convert.
  checks.yaml-conversion-limits =
    pkgs.runCommand "nxube-check-yaml-conversion-limits"
      { nativeBuildInputs = [ (pkgs.python3.withPackages (ps: [ ps.pyyaml ])) ]; }
      ''
        convert() { python3 -I ${../lib/yaml2json.py} "$1" "$(basename "$1")"; }
        fails() {
          if convert "$1" > out.json 2> err.txt; then
            echo "$1 was accepted:"; cat out.json; exit 1
          fi
          grep -qF "$2" err.txt || { echo "unclear error for $1:"; cat err.txt; exit 1; }
        }
        fails ${src}/tests/fixtures/yaml/big-int.yaml "big-int.yaml: line 4: integer 12345678901234567890 is outside the signed 64-bit range"
        echo 'a: !!null foo' > null-tag.yaml
        fails null-tag.yaml "null-tag.yaml: line 1: cannot decode \`foo' as null"
        python3 -c 'print("a: " + "[" * 5000 + "1" + "]" * 5000)' > deep.yaml
        convert deep.yaml > deep.json
        python3 -c 'import json, sys; sys.setrecursionlimit(100000); v = json.load(open("deep.json"))[0]["a"]
        for _ in range(5000): v = v[0]
        assert v == 1, v'
        echo "YAML conversion limits hold" | tee "$out"
      '';

  # Task 2.8: raw manifests from a multi-document YAML file (IFD).
  ifdChecks.manifests-from-yaml =
    let
      rendered =
        (nxube.evalRelease {
          modules = [
            {
              name = "demo";
              namespace = "apps";
              manifests = nxube.manifestsFromYAML { inherit pkgs; } "${src}/tests/fixtures/manifests/app.yaml";
            }
          ];
        }).config.rendered;
      summary = map (m: "${m.kind}/${m.metadata.namespace or "-"}/${m.metadata.name}") rendered;
      api = lib.findFirst (m: m.kind == "Deployment") null rendered;
    in
    assert
      summary == [
        "ClusterRole/-/web-reader"
        "ConfigMap/apps/settings"
        "Service/frontend/web"
        "Deployment/apps/api"
      ];
    # Read as kubectl reads YAML: octal, YAML 1.1 booleans, quoted strings.
    assert (builtins.head api.spec.template.spec.volumes).secret.defaultMode == 256;
    assert api.spec.template.spec.automountServiceAccountToken == false;
    assert
      api.metadata.annotations == {
        mode = "0400";
        flag = "no";
      };
    pkgs.writeText "nxube-ifd-manifests-from-yaml.json" (builtins.toJSON rendered);

  # Task 3.2: package values from YAML (IFD), type-checked and merged.
  ifdChecks.values-from-yaml =
    let
      rendered =
        (nxube.evalRelease {
          modules = [
            {
              name = "demo";
              instances.web = {
                package = "${src}/tests/fixtures/packages/web.nix";
                values = nxube.importYAML { inherit pkgs; } "${src}/tests/fixtures/values/values.yaml";
              };
            }
          ];
        }).config.rendered;
      find = kind: lib.findFirst (m: m.kind == kind) null rendered;
    in
    # 010 is octal and `yes` a boolean, as kubectl reads YAML.
    assert (find "Deployment").spec.replicas == 8;
    assert (builtins.head (find "Ingress").spec.rules).host == "yaml.airgap";
    pkgs.writeText "nxube-ifd-values-from-yaml.json" (builtins.toJSON rendered);

  ifdChecks.crd-from-yaml =
    let
      crds = nxube.crd.fromYAML { inherit pkgs; } "${fixture}.yaml";
      rendered =
        (nxube.evalRelease {
          modules = [
            {
              name = "demo";
              namespace = "apps";
              inherit crds;
              resources."certificates.cert-manager.io".web-tls.spec = {
                secretName = "web-tls";
                issuerRef.name = "ca";
              };
            }
          ];
        }).config.rendered;
    in
    assert (builtins.head rendered).apiVersion == "cert-manager.io/v1";
    # A `kind: List` of CRDs (kubectl's output) registers its items; an empty
    # List with null `items` adds nothing.
    assert
      map (d: "${d.group}/${d.kind}") (nxube.crd.fromYAML { inherit pkgs; } "${src}/tests/fixtures/crds/widget-list.yaml")
      == [ "example.com/Widget" ];
    pkgs.writeText "nxube-ifd-crd-from-yaml.json" (builtins.toJSON rendered);
}
