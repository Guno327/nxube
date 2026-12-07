# `nix run .#bench [-- runs [budget-seconds]]` (task 2.9): time evaluation and
# rendering of the benchmark release with a warm store. Fails when the median
# wall time exceeds the budget (default 2.0 s, design risk "evaluation time").
{
  pkgs,
  lib,
  src,
  nixpkgsSrc,
}:
let
  expr = pkgs.writeText "nxube-bench.nix" ''
    let
      lib = import ${nixpkgsSrc}/lib;
      nxube = import ${src}/lib { inherit lib; };
      release = nxube.evalRelease { modules = [ ${src}/tests/bench/release.nix ]; };
    in
    builtins.toJSON release.config.rendered
  '';
in
pkgs.writeShellApplication {
  name = "nxube-bench";
  runtimeInputs = [
    pkgs.nix
    pkgs.coreutils
    pkgs.jq
    pkgs.gawk
  ];
  text = ''
    runs=''${1:-5}
    budget=''${2:-2.0}
    # Bash arithmetic reads a non-number as 0, and with no runs there is no
    # median to compare: reject both instead of printing OK.
    [[ $runs =~ ^[1-9][0-9]*$ ]] || { echo "nxube-bench: runs must be a positive integer, got '$runs'" >&2; exit 2; }
    [[ $budget =~ ^[0-9]*\.?[0-9]+$ ]] || { echo "nxube-bench: budget must be a number of seconds, got '$budget'" >&2; exit 2; }
    # Isolate from the host's nix.conf (it may hold settings this nix does not know).
    NIX_CONF_DIR=$(mktemp -d)
    export NIX_CONF_DIR NIX_STATE_DIR=''${TMPDIR:-/tmp}/nxube-bench-state
    out=$(mktemp)
    trap 'rm -f "$out"; rmdir "$NIX_CONF_DIR"' EXIT

    nix-instantiate --eval --strict --readonly-mode ${expr} > "$out"
    kinds=$(jq -r 'fromjson | map(.kind) | unique | length' "$out")
    resources=$(jq -r 'fromjson | length' "$out")
    echo "benchmark release: $resources resources, $kinds kinds"

    times=()
    for ((i = 1; i <= runs; i++)); do
      start=$(date +%s%N)
      nix-instantiate --eval --strict --readonly-mode ${expr} > /dev/null
      end=$(date +%s%N)
      t=$(awk -v ns=$((end - start)) 'BEGIN { printf "%.3f", ns / 1e9 }')
      times+=("$t")
      echo "run $i: ''${t}s"
    done

    median=$(printf '%s\n' "''${times[@]}" | sort -n | awk '{ a[NR] = $1 } END { print (NR % 2) ? a[(NR + 1) / 2] : (a[NR / 2] + a[NR / 2 + 1]) / 2 }')
    stats=$(NIX_SHOW_STATS=1 NIX_SHOW_STATS_PATH=/dev/stdout nix-instantiate --eval --strict --readonly-mode ${expr} 2>/dev/null | tail -n +2 | jq -r '"cpu \(.cpuTime | . * 1000 | round) ms, \(.nrThunks) thunks, heap \(.gc.heapSize / 1048576 | round) MiB"' 2>/dev/null || echo "stats unavailable")
    echo "median: ''${median}s (budget ''${budget}s); $stats"
    if awk -v m="$median" -v b="$budget" 'BEGIN { exit !(m > b) }'; then
      echo "FAIL: median evaluation time exceeds the budget" >&2
      exit 1
    fi
    echo "OK"
  '';
}
