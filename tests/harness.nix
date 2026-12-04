# Test harness used by the flake checks.
#
# mkUnitCheck: pure value tests in `lib.debug.runTests` form
#   ({ testName = { expr; expected; }; }). Evaluated at check time; the check
#   fails and prints every failing case if any expr differs from expected.
#
# mkErrorCheck: expected-failure tests. Each case is
#   { file = "tests/errors/cases/x.nix"; message = "<ERE matched against stderr>"; }
#   (`file` is relative to the repository root, so it resolves inside `src`;
#   `abortOnWarn = true` makes lib.warn fatal so a warning can be matched;
#   `noIFD = true` evaluates with allow-import-from-derivation = false)
#   where the file is a function `{ lib, nxube }: <expression>` (it may also
#   take `pkgs`, which is then nixpkgs for the build system). The check runs
#   `nix-instantiate --eval --strict` inside the build sandbox against a
#   throwaway local store and passes only if evaluation fails AND stderr
#   matches `message`. This is what lets tests assert on error text (option
#   paths, file names), which `builtins.tryEval` cannot see.
{ pkgs, lib }:
{
  mkUnitCheck =
    { name, tests }:
    let
      failures = lib.debug.runTests tests;
      count = builtins.length (builtins.attrNames tests);
    in
    pkgs.runCommand "nxube-check-${name}"
      {
        passAsFile = [ "report" ];
        report =
          if failures == [ ] then
            "${toString count} tests passed\n"
          else
            builtins.toJSON failures;
        failed = if failures == [ ] then "" else "1";
      }
      ''
        if [ -n "$failed" ]; then
          echo "FAILED unit tests (${name}):"
          ${pkgs.jq}/bin/jq . "$reportPath"
          exit 1
        fi
        cat "$reportPath"
        cp "$reportPath" "$out"
      '';

  mkErrorCheck =
    {
      name,
      cases,
      src,
      nixpkgsSrc,
    }:
    let
      caseList = lib.mapAttrsToList (n: c: {
        name = n;
        inherit (c) message;
        abortOnWarn = c.abortOnWarn or false;
        noIFD = c.noIFD or false;
        file = "${src}/${c.file}";
      }) cases;
      casesJSON = builtins.toJSON caseList;
    in
    pkgs.runCommand "nxube-check-${name}"
      {
        nativeBuildInputs = [
          pkgs.nix
          pkgs.jq
        ];
        passAsFile = [ "casesJSON" ];
        inherit casesJSON;
      }
      ''
        export TEST_ROOT=$PWD/test-tmp
        export NIX_BUILD_HOOK= NIX_CONF_DIR=$TEST_ROOT/etc NIX_LOCALSTATE_DIR=$TEST_ROOT/var
        export NIX_LOG_DIR=$TEST_ROOT/var/log/nix NIX_STATE_DIR=$TEST_ROOT/var/nix
        export NIX_STORE_DIR=$TEST_ROOT/store HOME=$TEST_ROOT/home PAGER=cat
        mkdir -p "$HOME"
        nix-store --init

        pass=0 fail=0
        n=$(jq length "$casesJSONPath")
        for ((i = 0; i < n; i++)); do
          cname=$(jq -r ".[$i].name" "$casesJSONPath")
          cfile=$(jq -r ".[$i].file" "$casesJSONPath")
          cmsg=$(jq -r ".[$i].message" "$casesJSONPath")
          # abortOnWarn: lib.warn throws, so warning text can be matched.
          if [ "$(jq -r ".[$i].abortOnWarn" "$casesJSONPath")" = true ]; then export NIX_ABORT_ON_WARN=1; else unset NIX_ABORT_ON_WARN; fi
          ifd=true
          if [ "$(jq -r ".[$i].noIFD" "$casesJSONPath")" = true ]; then ifd=false; fi
          if nix-instantiate --eval --strict --readonly-mode --show-trace \
               --option allow-import-from-derivation "$ifd" \
               --arg lib 'import ${nixpkgsSrc}/lib' \
               --arg nxube 'import ${src}/lib { lib = import ${nixpkgsSrc}/lib; }' \
               --arg pkgs 'import ${nixpkgsSrc} { system = "${pkgs.stdenv.hostPlatform.system}"; }' \
               -E "{ lib, nxube, pkgs }: let f = import $cfile; in f (builtins.intersectAttrs (builtins.functionArgs f) { inherit lib nxube pkgs; })" \
               >stdout 2>stderr; then
            echo "FAIL $cname: evaluation succeeded, expected an error matching: $cmsg"
            fail=$((fail + 1))
          elif grep -Ezq -- "$cmsg" stderr; then  # -z: one record, so .* spans lines
            echo "PASS $cname"
            pass=$((pass + 1))
          else
            echo "FAIL $cname: error did not match: $cmsg"
            sed 's/^/    | /' stderr | head -40
            fail=$((fail + 1))
          fi
        done

        echo "${name}: $pass passed, $fail failed"
        [ "$fail" -eq 0 ]
        echo "$pass passed" > "$out"
      '';
}
