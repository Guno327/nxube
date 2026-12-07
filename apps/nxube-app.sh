# shellcheck shell=bash
# nxube deployment apps (design D6, D13-D17). One script for every action:
#   nxube-app <diff|validate|deploy|test|destroy> [options]
# NXUBE_RELEASE_DIR is the release's render output (set by the per-release
# wrapper). Runs only pinned tools from its closure; never calls nix.

readonly EXIT_OK=0 EXIT_CHANGES=1 EXIT_USAGE=2 EXIT_CLUSTER=3 EXIT_FAILED=4 EXIT_TIMEOUT=5 EXIT_LOCKED=6 EXIT_CONTEXT=7

release_dir=${NXUBE_RELEASE_DIR:?NXUBE_RELEASE_DIR is not set}
meta() { jq -r "$1" "$release_dir/release.json"; }
release=$(meta .name)
namespace=$(meta .namespace)
declared_context=$(meta '.context // empty')

usage() {
  cat <<USAGE
Usage: ${NXUBE_APP_NAME:-nxube-app ACTION} [options]

Actions: diff, validate, deploy, test, destroy (release \`$release')

Options:
  --kubeconfig FILE    kubeconfig to use (default: \$KUBECONFIG or ~/.kube/config)
  --context NAME       kubeconfig context; skips the release's context guard
  --output text|json   output format (default: text)
  --timeout DURATION   readiness timeout per resource, e.g. 5m (default: release setting)
  --force-conflicts    deploy: take ownership of fields other managers own
  --recreate           deploy: delete and recreate resources with immutable changes
  --force-unlock       remove a stale deploy lock before starting
  --yes                destroy: do not ask for confirmation
  -h, --help           show this help

Exit codes:
  0 success / no changes       4 validation or apply failure
  1 changes pending (diff)     5 readiness timeout or failed Job
  2 usage error                6 lock held by another run
  3 cluster unreachable        7 context mismatch
USAGE
}

# die <code> <message>: report and exit. The code is also written to
# $work/died, so the exit trap knows it was intended even when die ran in a
# command substitution. Invariant: a caller of a function that can die in a
# command substitution must then exit with the same code at once
# (`x=$(f) || exit $?`), never ignore the failure; otherwise a later
# unexpected exit with that code would pass for an intended one.
die() {
  local code=$1
  shift
  echo "nxube: $*" >&2
  [[ -n ${work:-} && -d ${work:-} ]] && echo "$code" >"$work/died"
  exit "$code"
}
# leave <code>: exit with a documented code that a function returned.
leave() {
  exit_intended=1
  exit "$1"
}
warn() { echo "nxube: warning: $*" >&2; }
info() { echo "$*" >&2; }

# --- workspace and manifests -------------------------------------------------------

# Private scratch space for resolved manifests (they may hold secrets): tmpfs
# when available, mode 700, removed on exit.
# A writable XDG_RUNTIME_DIR first (it may be inherited from another user,
# e.g. after su), then /dev/shm, then TMPDIR.
for scratch in "${XDG_RUNTIME_DIR:-}" /dev/shm "${TMPDIR:-/tmp}"; do
  [[ -n $scratch && -d $scratch && -w $scratch ]] && break
done
work=$(mktemp -d "$scratch/nxube.XXXXXX")
chmod 700 "$work"
# On exit: stop renewing and release the deploy lock (if held), then remove
# the work dir.
renew_pid=""
results="$work/results.jsonl"
: >"$results"
output=text action="" exit_intended=""
on_exit() {
  local code=$? died=""
  # Only die, leave and an interruption (130) exit non-zero on purpose. Any
  # other code is a command that errexit stopped on; it must not pass for a
  # documented one (1 is "changes pending", 5 "timeout", ...).
  [[ -f $work/died ]] && died=$(<"$work/died")
  if ((code != 0 && code != 130)) && [[ -z $exit_intended && $code != "$died" ]]; then
    echo "nxube: stopped after an unexpected error (exit status $code)" >&2
    code=$EXIT_FAILED
  fi
  if [[ -n $renew_pid ]]; then
    kill "$renew_pid" 2>/dev/null || true
    release_lock
  fi
  [[ $output == json ]] && emit_json "$code"
  rm -rf "$work"
  exit "$code"
}

# emit_json <exit-code> (D16): the run's one JSON document, on the original stdout.
emit_json() {
  jq -s --arg release "$release" --arg app "$action" --argjson code "$1" '{
    release: $release, app: $app,
    outcome: (["success", "changes", "usage-error", "unreachable", "failed", "timeout", "locked", "context-mismatch"][$code] // "interrupted"),
    exitCode: $code, resources: .}' "$results" >&"$json_fd"
}
json_fd=1
trap on_exit EXIT
trap 'exit 130' INT TERM

readonly SECRET_PREFIX="nxube-secret:v1:"

# phase_json <file.yaml> <out.json>: the documents as a v1 List.
phase_json() {
  yq eval-all -o=json -I=0 '[.] | map(select(. != null))' "$1" |
    jq '{apiVersion: "v1", kind: "List", items: .}' >"$2"
}

# resolve_secrets <in.json> <out.json> (design D7): replace placeholders with
# the referenced file or environment variable, base64-encoded under `data`,
# as-is under `stringData`. Contents are used exactly, trailing newline included.
resolve_secrets() {
  local in=$1 out=$2 map="$work/secret-map.json" ref spec file var n=0 b64
  echo '{}' >"$map"
  local -a refs
  mapfile -t refs < <(jq -r --arg p "$SECRET_PREFIX" '
    [.items[] | select(.apiVersion == "v1" and .kind == "Secret")
      | ((.data // {}), (.stringData // {})) | .[]
      | select(type == "string" and startswith($p))] | unique | .[]' "$in")
  for ref in "${refs[@]}"; do
    spec=$(printf '%s' "${ref#"$SECRET_PREFIX"}" | base64 -d 2>/dev/null) ||
      die "$EXIT_FAILED" "invalid secret reference $ref"
    file=$(jq -r '.file // empty' <<<"$spec")
    var=$(jq -r '.env // empty' <<<"$spec")
    n=$((n + 1))
    if [[ -n $file ]]; then
      [[ -f $file && -r $file ]] || die "$EXIT_FAILED" "secret file $file (referenced by nxube.secretRef) is not readable"
      cp "$file" "$work/secret.$n"
    elif [[ -n $var ]]; then
      # From the environment only, never one of this script's variables.
      # printenv adds a newline, which is cut off again.
      printenv -- "$var" >"$work/secret.$n.env" ||
        die "$EXIT_FAILED" "environment variable $var (referenced by nxube.secretRef) is not set"
      head -c -1 "$work/secret.$n.env" >"$work/secret.$n"
      rm -f "$work/secret.$n.env"
    else
      die "$EXIT_FAILED" "secret reference $spec has neither file nor env"
    fi
    b64=$(base64 -w0 <"$work/secret.$n")
    jq --arg k "$ref" --rawfile raw "$work/secret.$n" --arg b64 "$b64" \
      '.[$k] = {raw: $raw, b64: $b64}' "$map" >"$map.new"
    mv "$map.new" "$map"
    rm -f "$work/secret.$n"
  done
  jq --slurpfile m "$map" --arg p "$SECRET_PREFIX" '
    def sub(f): if type == "string" and startswith($p) then $m[0][.][f] else . end;
    .items |= map(
      if .apiVersion == "v1" and .kind == "Secret" then
        (if .data then .data |= map_values(sub("b64")) else . end)
        | (if .stringData then .stringData |= map_values(sub("raw")) else . end)
      else . end)' "$in" >"$out"
  rm -f "$map"
}

# prepare <name>: $work/<name>.json from <name>.yaml, secrets resolved.
prepare() {
  phase_json "$release_dir/$1.yaml" "$work/$1.raw.json"
  local bad
  bad=$(jq -r '.items[] | select((.metadata.annotations["nxube.dev/timeout"] // "5m") | test("^0*[1-9][0-9]*[smh]$") | not)
    | "\(.kind)/\(.metadata.name) has nxube.dev/timeout \(.metadata.annotations["nxube.dev/timeout"] | @json)"' "$work/$1.raw.json")
  [[ -z $bad ]] || die "$EXIT_FAILED" "invalid duration (use e.g. 90s, 5m, 1h): ${bad//$'\n'/, }"
  resolve_secrets "$work/$1.raw.json" "$work/$1.json"
  rm -f "$work/$1.raw.json"
}

readonly PHASES=(pre-deploy main post-deploy test pre-destroy post-destroy)

# Hidden action for tests: resolve every phase into DIR, without a cluster.
if [[ ${1:-} == __resolve ]]; then
  out=${2:?__resolve needs a directory}
  for f in namespace "${PHASES[@]}"; do
    prepare "$f"
    cp "$work/$f.json" "$out/$f.json"
  done
  exit "$EXIT_OK"
fi

# --- arguments ----------------------------------------------------------------

action=${1:-}
[[ $action == -h || $action == --help ]] && { usage; exit "$EXIT_OK"; }
case $action in
  diff | validate | deploy | test | destroy) shift ;;
  *) usage >&2; die "$EXIT_USAGE" "unknown action \`$action'" ;;
esac

kubeconfig="" context="" output=text timeout="" force_conflicts="" recreate="" force_unlock="" yes=""
while (($#)); do
  case $1 in
    --kubeconfig) [[ -n ${2:-} ]] || die "$EXIT_USAGE" "--kubeconfig needs a file"; kubeconfig=$2; shift 2 ;;
    --context) [[ -n ${2:-} ]] || die "$EXIT_USAGE" "--context needs a name"; context=$2; shift 2 ;;
    --output) [[ -n ${2:-} ]] || die "$EXIT_USAGE" "--output needs text or json"; output=$2; shift 2 ;;
    --timeout) [[ -n ${2:-} ]] || die "$EXIT_USAGE" "--timeout needs a duration"; timeout=$2; shift 2 ;;
    --force-conflicts) force_conflicts=1; shift ;;
    --recreate) recreate=1; shift ;;
    --force-unlock) force_unlock=1; shift ;;
    --yes) yes=1; shift ;;
    -h | --help) usage; exit "$EXIT_OK" ;;
    *) usage >&2; die "$EXIT_USAGE" "unknown option \`$1'" ;;
  esac
done
[[ $output == text || $output == json ]] || { output=text; die "$EXIT_USAGE" "--output must be text or json"; }
# JSON mode: stdout carries only the final document; everything else goes to stderr.
if [[ $output == json ]]; then
  exec 3>&1 1>&2
  json_fd=3
fi

# seconds <duration>: "90s", "5m", "1h" -> seconds; fails on anything else
# (the same form as deploy.timeout and nxube.dev/timeout), and on zero,
# which kubectl would read as "wait forever".
seconds() {
  [[ $1 =~ ^([0-9]+)([smh])$ ]] || return 1
  local n=$((10#${BASH_REMATCH[1]}))
  ((n > 0)) || return 1
  case ${BASH_REMATCH[2]} in
    s) echo "$n" ;;
    m) echo $((n * 60)) ;;
    h) echo $((n * 3600)) ;;
  esac
}
if [[ -n $timeout ]]; then
  seconds "$timeout" >/dev/null || die "$EXIT_USAGE" "invalid --timeout \`$timeout' (use e.g. 90s, 5m, 1h)"
fi
default_timeout=${timeout:-$(meta .timeout)}
seconds "$default_timeout" >/dev/null || die "$EXIT_FAILED" "invalid deploy.timeout \`$default_timeout' in the release (use e.g. 90s, 5m, 1h)"

kube_args=()
[[ -n $kubeconfig ]] && kube_args+=(--kubeconfig "$kubeconfig")
[[ -n $context ]] && kube_args+=(--context "$context")
kc() { kubectl "${kube_args[@]}" "$@"; }

# --- context guard (D6b) --------------------------------------------------------

if [[ -n $context ]]; then
  active_context=$context
else
  active_context=$(kc config current-context 2>/dev/null) ||
    die "$EXIT_CLUSTER" "the kubeconfig has no current context; pass --context"
  if [[ -n $declared_context && $active_context != "$declared_context" ]]; then
    die "$EXIT_CONTEXT" "current context is \`$active_context' but release \`$release' targets \`$declared_context'; switch with \`kubectl config use-context $declared_context' or pass --context"
  fi
fi

# --- proxy warning (D6c) --------------------------------------------------------
# The rules of Go's golang.org/x/net/http/httpproxy, which kubectl uses.

ipv4_to_int() {
  local a b c d
  IFS=. read -r a b c d <<<"$1"
  echo $(((a << 24) + (b << 16) + (c << 8) + d))
}
is_ipv4() { [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; }

# ipv6_hex <address>: the address as 32 hex digits; fails if it is not IPv6.
ipv6_hex() {
  local a=$1 head tail g out="" fill
  local -a h=() t=()
  [[ $a == *:* && $a =~ ^[0-9a-fA-F:]+$ ]] || return 1
  if [[ $a == *::* ]]; then
    head=${a%%::*} tail=${a#*::}
    [[ $tail == *::* ]] && return 1
    [[ -n $head ]] && IFS=: read -ra h <<<"$head"
    [[ -n $tail ]] && IFS=: read -ra t <<<"$tail"
    fill=$((8 - ${#h[@]} - ${#t[@]}))
    ((fill >= 1)) || return 1
  else
    IFS=: read -ra h <<<"$a"
    ((${#h[@]} == 8)) || return 1
    fill=0
  fi
  for g in "${h[@]}"; do [[ $g =~ ^[0-9a-fA-F]{1,4}$ ]] || return 1; out+=$(printf '%04x' "0x$g"); done
  while ((fill-- > 0)); do out+="0000"; done
  for g in "${t[@]}"; do [[ $g =~ ^[0-9a-fA-F]{1,4}$ ]] || return 1; out+=$(printf '%04x' "0x$g"); done
  echo "$out"
}

# ip_key <address>: a canonical form for comparing addresses ("" if not an IP).
ip_key() {
  if is_ipv4 "$1"; then ipv4_to_int "$1"; else ipv6_hex "$1" || true; fi
}

# in_cidr <address> <cidr>: IPv4 or IPv6.
in_cidr() {
  local host=$1 net=${2%/*} bits=${2#*/} mask a b full rem
  [[ $bits =~ ^[0-9]+$ ]] || return 1
  if is_ipv4 "$host" && is_ipv4 "$net"; then
    ((bits <= 32)) || return 1
    mask=$(((0xFFFFFFFF << (32 - bits)) & 0xFFFFFFFF))
    ((($(ipv4_to_int "$host") & mask) == ($(ipv4_to_int "$net") & mask)))
    return
  fi
  a=$(ipv6_hex "$host") && b=$(ipv6_hex "$net") || return 1
  ((bits <= 128)) || return 1
  full=$((bits / 4)) rem=$((bits % 4))
  [[ ${a:0:full} == "${b:0:full}" ]] || return 1
  ((rem == 0)) || (((0x${a:full:1} >> (4 - rem)) == (0x${b:full:1} >> (4 - rem))))
}

# Does NO_PROXY ($3) exempt host $1, port $2? Like Go: localhost and loopback
# addresses never use the proxy; entries are "*", CIDRs, IPs (with an
# optional :port), and domains: "example.com" matches it and its
# subdomains, ".example.com" and "*.example.com" only the subdomains.
no_proxy_matches() {
  local host=${1,,} port=$2 entry ehost eport hostkey
  local -a entries
  [[ $host == localhost ]] && return 0
  is_ipv4 "$host" && [[ $host == 127.* ]] && return 0
  hostkey=$(ip_key "$host")
  [[ $hostkey == 00000000000000000000000000000001 ]] && return 0
  IFS=, read -ra entries <<<"$3"
  for entry in "${entries[@]}"; do
    entry=${entry//[[:space:]]/}
    entry=${entry,,}
    [[ -z $entry ]] && continue
    [[ $entry == "*" ]] && return 0
    if [[ $entry == */* ]]; then
      [[ -n $hostkey ]] && in_cidr "$host" "$entry" && return 0
      continue
    fi
    eport=""
    if [[ $entry =~ ^\[(.*)\]:(.*)$ ]]; then
      ehost=${BASH_REMATCH[1]} eport=${BASH_REMATCH[2]}
    elif [[ $entry =~ ^([^:]*):([^:]*)$ ]]; then
      ehost=${BASH_REMATCH[1]} eport=${BASH_REMATCH[2]}
    else
      ehost=$entry
    fi
    [[ -z $ehost ]] && continue
    if [[ -n $(ip_key "$ehost") ]]; then
      [[ -n $hostkey && $(ip_key "$ehost") == "$hostkey" ]] && [[ -z $eport || $eport == "$port" ]] && return 0
      continue
    fi
    [[ $ehost == "*."* ]] && ehost=${ehost#\*}
    if [[ $ehost == .* ]]; then
      [[ $host == *"$ehost" ]] || continue
    else
      [[ $host == "$ehost" || $host == *".$ehost" ]] || continue
    fi
    [[ -z $eport || $eport == "$port" ]] && return 0
  done
  return 1
}

server=$(kc config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null || true)
api_host=${server#*://}
api_host=${api_host%%/*}
case $server in http://*) api_port=80 ;; *) api_port=443 ;; esac
if [[ $api_host =~ ^\[(.*)\](:([0-9]+))?$ ]]; then
  api_host=${BASH_REMATCH[1]} api_port=${BASH_REMATCH[3]:-$api_port}
elif [[ $api_host == *:* ]]; then
  api_port=${api_host##*:} api_host=${api_host%:*}
fi
proxy=${HTTPS_PROXY:-${https_proxy:-}}
if [[ -n $proxy && -n $api_host ]] && ! no_proxy_matches "$api_host" "$api_port" "${NO_PROXY:-${no_proxy:-}}"; then
  warn "HTTPS_PROXY is set and the API server host \`$api_host' is not matched by NO_PROXY: requests to the API server will go through the proxy"
fi

# --- connection -----------------------------------------------------------------

if ! kc version --request-timeout=15s -o json >/dev/null 2>"$work/version.err"; then
  die "$EXIT_CLUSTER" "cannot reach the API server ${server:-of context $active_context}: $(tail -n 1 "$work/version.err")"
fi

info "nxube: $action release \`$release' (namespace $namespace, context $active_context)"

# --- helpers --------------------------------------------------------------------

applyset_name() { echo "nxube-$release-$1"; }
count() { jq '.items | length' "$1"; }
ref_of() { jq -r '"\(.kind)/\(.metadata.name)" + (if .metadata.namespace then " -n \(.metadata.namespace)" else "" end)'; }

# --- namespace (D11) ------------------------------------------------------------

ensure_namespace() {
  if [[ $(meta .ownsNamespace) == true ]]; then
    # Every release applies with the same field manager, so applying would
    # silently move a namespace that another release owns to this one.
    local owner
    owner=$(kc get namespace "$namespace" --ignore-not-found -o jsonpath='{.metadata.labels.nxube\.dev/release}') ||
      die "$EXIT_FAILED" "could not read namespace $namespace"
    if [[ -n $owner && $owner != "$release" ]]; then
      die "$EXIT_FAILED" "namespace \`$namespace' belongs to release \`$owner' (label nxube.dev/release); release \`$release' cannot also own it; nothing was changed"
    fi
    prepare namespace
    kc apply --server-side --field-manager=nxube -f "$work/namespace.json" >/dev/null ||
      die "$EXIT_FAILED" "could not create namespace $namespace"
    info "namespace/$namespace applied"
  elif ! kc get namespace "$namespace" -o name >/dev/null 2>&1; then
    die "$EXIT_FAILED" "namespace \`$namespace' does not exist and release \`$release' does not own it (set namespace.create = true, or create it first); nothing was changed"
  fi
}

# --- readiness (D6a) ------------------------------------------------------------

# get_live <kind> <name> <namespace>: the object's JSON. Returns 0, 3 when it
# does not exist, or 1 on another error (message in $work/get.err).
get_live() {
  kc get "$1" "$2" -n "$3" -o json 2>"$work/get.err" && return 0
  grep -q NotFound "$work/get.err" && return 3
  return 1
}

# poll_failed <kind/name>: count a failed read; after 5 in a row, report it
# and fail (exit 4). Uses the caller's `errors`.
poll_failed() {
  errors=$((errors + 1))
  ((errors < 5)) && return 0
  cat "$work/get.err" >&2
  info "could not read $1 (5 attempts)"
  return "$EXIT_FAILED"
}

# UIDs of the Jobs applied by this run, by "namespace/name", read right after
# each apply: a Job with a TTL may be deleted before its wait starts (it
# waits behind slower resources), and its events are matched by UID.
declare -A job_uids=()
# note_job_uids <phase.json>: record them (a Job already gone stays unknown).
note_job_uids() {
  local name ns uid jobs
  jobs=$(jq -r '.items[] | select(.kind == "Job") | [.metadata.name, .metadata.namespace] | join("\u001f")' "$1") ||
    die "$EXIT_FAILED" "could not read $1"
  while IFS=$'\x1f' read -r name ns; do
    [[ -z $name ]] && continue
    uid=$(kc get job "$name" -n "$ns" -o jsonpath='{.metadata.uid}' 2>/dev/null) || uid=""
    [[ -n $uid ]] && job_uids[$ns/$name]=$uid
  done <<<"$jobs"
  return 0
}

# job_outcome <name> <namespace> <uid>: for a Job that is gone, its outcome
# from the Job controller's events, which outlive it: "complete", a failure
# reason, "other: <reasons>" for warnings of unknown meaning, or nothing
# when no event tells.
job_outcome() {
  kc get events -n "$2" --field-selector "involvedObject.kind=Job,involvedObject.name=$1" -o json 2>"$work/get.err" |
    jq -r --arg uid "$3" '[.items[] | select(.involvedObject.uid == $uid)] as $e | [$e[].reason] as $r
      | (["BackoffLimitExceeded", "DeadlineExceeded", "PodFailurePolicy", "FailedIndexes", "MaxFailedIndexesExceeded"]
          | map(select(. as $f | $r | index($f))) | first)
        // (if ($r | index("Completed")) then "complete" else empty end)
        // ([$e[] | select(.type == "Warning") | .reason] | unique
            | if length > 0 then "other: " + join(", ") else empty end)'
}

# wait_job <name> <namespace> <timeout-seconds> [ttlSecondsAfterFinished]:
# until Complete; Failed or the timeout ends the deploy (exit 5) with the
# Job's status. A Job with a TTL may be deleted as soon as it finishes; its
# events then tell how it ended.
wait_job() {
  local name=$1 ns=$2 limit=$3 ttl=${4:-} start status json code errors=0 outcome try
  local uid=${job_uids[$2/$1]:-}
  start=$(date +%s)
  while :; do
    json=$(get_live job "$name" "$ns") && code=0 || code=$?
    case $code in
      0)
        errors=0
        if ! uid=$(jq -r --arg u "$uid" '.metadata.uid // $u' <<<"$json") ||
          ! status=$(jq -r '
            [.status.conditions // [] | .[] | select(.status == "True") | .type] as $c
            | if ($c | index("Complete")) then "complete"
              elif ($c | index("Failed")) then "failed" else "running" end' <<<"$json"); then
          info "could not read the status of job/$name"
          return "$EXIT_FAILED"
        fi
        ;;
      3)
        if [[ -z $ttl ]]; then
          info "job/$name was deleted before it completed"
          return "$EXIT_TIMEOUT"
        fi
        outcome=""
        if [[ -n $uid ]]; then
          # The event is recorded after the status the TTL controller acts
          # on: look again shortly before concluding there is none.
          for try in 1 2 3; do
            if ! outcome=$(job_outcome "$name" "$ns" "$uid"); then
              cat "$work/get.err" >&2
              info "job/$name was deleted (ttlSecondsAfterFinished: $ttl) and its events could not be read"
              return "$EXIT_FAILED"
            fi
            [[ -n $outcome ]] && break
            ((try < 3)) && sleep 1
          done
        fi
        case $outcome in
          complete)
            info "job/$name completed (deleted after finishing, ttlSecondsAfterFinished: $ttl)"
            return 0
            ;;
          "")
            info "job/$name was deleted (ttlSecondsAfterFinished: $ttl) before its result could be read, and no event tells how it ended (events can be missing: the controller rate-limits them); give it a longer ttlSecondsAfterFinished (e.g. 600)"
            return "$EXIT_TIMEOUT"
            ;;
          other:*)
            info "job/$name was deleted (ttlSecondsAfterFinished: $ttl) without a Completed event; its warnings: ${outcome#other: }"
            return "$EXIT_TIMEOUT"
            ;;
          *)
            info "job/$name failed ($outcome) and was deleted (ttlSecondsAfterFinished: $ttl)"
            return "$EXIT_TIMEOUT"
            ;;
        esac
        ;;
      *) poll_failed "job/$name" || return $?; status=unknown ;;
    esac
    case $status in
      complete) return 0 ;;
      failed)
        info "job/$name failed:"
        jq -r '.status.conditions[]? | select(.status == "True") | "  \(.type): \(.reason // "") \(.message // "")"' <<<"$json" >&2 || true
        kc logs "job/$name" -n "$ns" --tail=20 2>/dev/null | sed 's/^/  | /' >&2 || true
        return "$EXIT_TIMEOUT"
        ;;
    esac
    if (($(date +%s) - start >= limit)); then
      info "job/$name did not complete within ${limit}s"
      return "$EXIT_TIMEOUT"
    fi
    sleep 2
  done
}

# wait_pod <name> <namespace> <timeout-seconds>: until Succeeded or Ready.
wait_pod() {
  local name=$1 ns=$2 limit=$3 start state json code errors=0
  start=$(date +%s)
  while :; do
    json=$(get_live pod "$name" "$ns") && code=0 || code=$?
    case $code in
      0)
        errors=0
        state=$(jq -r '
          if .status.phase == "Succeeded" then "done"
          elif .status.phase == "Failed" then "failed"
          elif ([.status.conditions // [] | .[] | select(.type == "Ready" and .status == "True")] | length > 0)
            then "done" else "waiting" end' <<<"$json") ||
          { info "could not read the status of pod/$name"; return "$EXIT_FAILED"; }
        ;;
      3) info "pod/$name was deleted before it was ready"; return "$EXIT_TIMEOUT" ;;
      *) poll_failed "pod/$name" || return $?; state=unknown ;;
    esac
    case $state in
      done) return 0 ;;
      failed)
        info "pod/$name failed:"
        kc logs "pod/$name" -n "$ns" --all-containers --tail=20 2>/dev/null | sed 's/^/  | /' >&2 || true
        return "$EXIT_TIMEOUT"
        ;;
    esac
    if (($(date +%s) - start >= limit)); then
      info "pod/$name was not ready within ${limit}s"
      return "$EXIT_TIMEOUT"
    fi
    sleep 2
  done
}

# wait_ready <phase.json>: rollouts, Jobs and CRDs; everything else counts as
# ready once applied. Callers run it under `||`, where errexit is off, so
# every failure in here is handled explicitly.
wait_ready() {
  local file=$1 kind name ns t ttl items raw
  # Fields separated by \x1f, which (unlike a tab) keeps empty fields.
  items=$(jq -r '.items[] | [.kind, .metadata.name, (.metadata.namespace // ""),
    (.metadata.annotations["nxube.dev/timeout"] // ""),
    (.spec.ttlSecondsAfterFinished // "" | tostring)] | join("\u001f")' "$file") ||
    die "$EXIT_FAILED" "could not read $file"
  while IFS=$'\x1f' read -r kind name ns t ttl; do
    [[ -z $kind ]] && continue
    raw=${timeout:-${t:-$default_timeout}}
    t=$(seconds "$raw") || die "$EXIT_FAILED" "$kind/$name: invalid nxube.dev/timeout \`$raw'"
    case $kind in
      Deployment | StatefulSet | DaemonSet)
        kc rollout status "$kind/$name" -n "$ns" --timeout="${t}s" >&2 ||
          { info "$kind/$name was not ready within ${t}s"; return "$EXIT_TIMEOUT"; }
        ;;
      Job) wait_job "$name" "$ns" "$t" "$ttl" || return $? ;;
      Pod) wait_pod "$name" "$ns" "$t" || return $? ;;
      CustomResourceDefinition)
        kc wait --for=condition=Established "crd/$name" --timeout="${t}s" >/dev/null ||
          { info "crd/$name was not established within ${t}s"; return "$EXIT_TIMEOUT"; }
        ;;
    esac
  done <<<"$items"
  return 0
}

# --- apply ----------------------------------------------------------------------

# Members of a phase's ApplySet still in the cluster, as "kind.group/name -n ns".
# Fails (exit 4) when the parent or the members cannot be read, so callers
# never take a failed listing for an empty set: call it as
# `members=$(applyset_members <phase>) || exit $?`.
applyset_members() {
  local parent secret id kinds out
  parent=$(applyset_name "$1")
  secret=$(kc get secret "$parent" -n "$namespace" --ignore-not-found -o json) ||
    die "$EXIT_FAILED" "could not read the ApplySet parent secret/$parent of phase $1"
  [[ -z $secret ]] && return 0
  id=$(jq -r '.metadata.labels["applyset.kubernetes.io/id"] // ""' <<<"$secret")
  kinds=$(jq -r '.metadata.annotations["applyset.kubernetes.io/contains-group-kinds"] // ""' <<<"$secret")
  [[ -z $id || -z $kinds ]] && return 0
  out=$(kc get "$kinds" -A -l "applyset.kubernetes.io/part-of=$id" -o json) ||
    die "$EXIT_FAILED" "could not list the resources of phase $1 (kinds $kinds); stopping rather than treating them as gone"
  jq -r '.items[] | "\(.kind)\(if (.apiVersion | contains("/")) then "." + (.apiVersion | split("/")[0]) else "" end)/\(.metadata.name)\(if .metadata.namespace then " -n " + .metadata.namespace else "" end)"' <<<"$out"
}

# --- server-side dry run (D15) ------------------------------------------------------

# dry_run <file.json>: server-side dry-run apply; errors in $work/dryrun.err.
dry_run() {
  kc apply --server-side --dry-run=server --field-manager=nxube --force-conflicts \
    -f "$1" >/dev/null 2>"$work/dryrun.err"
}

# Causes of a rejection that only recreating the resource resolves: an
# immutable field, or a spec that must not change (StatefulSet, PVC, ...).
readonly IMMUTABLE_RE='field is immutable|: Forbidden: .*(is immutable|are forbidden)'

# immutable_fields <err-file>: when the dry-run rejection of one resource
# consists only of immutable changes, print their fields and succeed.
# kubectl prints one cause as `... "name" is invalid: <field>: <message>`,
# several as `* <field>: <message>` lines under that header.
immutable_fields() {
  local causes
  causes=$(sed -nE 's/^\* //p;t;s/.* is invalid: (.+)$/\1/p' "$1")
  [[ -n $causes ]] || return 1
  # A bracketed list ("[cause, cause]") cannot be split reliably.
  grep -q '^\[' <<<"$causes" && return 1
  grep -vqE "$IMMUTABLE_RE" <<<"$causes" && return 1
  cut -d: -f1 <<<"$causes" | paste -sd, -
}

# immutable <file.json>: after a failed dry run of the whole file, dry-run
# each resource alone. Prints "Kind\x1fname\x1fnamespace\x1ffields" for every
# resource rejected only for immutable changes; the errors of resources
# rejected for anything else go to $work/rejected.err.
immutable() {
  local i n item fields
  : >"$work/rejected.err"
  n=$(count "$1")
  for ((i = 0; i < n; i++)); do
    item=$(jq -c --argjson i "$i" '.items[$i]' "$1")
    kc apply --server-side --dry-run=server --field-manager=nxube --force-conflicts \
      -f - <<<"$item" >/dev/null 2>"$work/item.err" && continue
    if fields=$(immutable_fields "$work/item.err"); then
      jq -r --arg f "$fields" '[.kind, .metadata.name, .metadata.namespace // "", $f] | join("\u001f")' <<<"$item"
    else
      cat "$work/item.err" >>"$work/rejected.err"
    fi
  done
}

# item_of <file.json> <kind> <name> <namespace>: that item, as JSON.
item_of() {
  jq -c --arg k "$2" --arg n "$3" --arg ns "$4" \
    'first(.items[] | select(.kind == $k and .metadata.name == $n and (.metadata.namespace // "") == $ns))' "$1"
}

# rejected <phase> <message>: print the dry run's errors and stop (exit 4).
rejected() {
  if [[ -s $work/rejected.err ]]; then cat "$work/rejected.err" >&2; else cat "$work/dryrun.err" >&2; fi
  die "$EXIT_FAILED" "phase $1: $2"
}

# is_retained <member>: the live object has nxube.dev/retain=true.
is_retained() {
  local v
  # shellcheck disable=SC2086
  v=$(kc get $1 -o jsonpath='{.metadata.annotations.nxube\.dev/retain}' 2>/dev/null || true)
  [[ $v == true ]]
}

# release_orphans <phase> <file.json>: retained members no longer rendered
# leave the ApplySet (prune skips them) and are reported as orphaned.
release_orphans() {
  local phase=$1 file=$2 m members
  members=$(applyset_members "$phase") || exit $?
  local -A keep=()
  while read -r m; do keep[$m]=1; done < <(member_keys "$file")
  while read -r m; do
    [[ -z $m || -n ${keep[$m]:-} ]] && continue
    if is_retained "$m"; then
      # shellcheck disable=SC2086
      kc label $m applyset.kubernetes.io/part-of- >/dev/null ||
        die "$EXIT_FAILED" "could not take retained ${m%% -n *} out of the release"
      info "  ${m%% -n *} is retained: left in place and no longer part of the release (orphaned)"
      member_json "$m" | record "$phase" orphaned "retained; delete it by hand if no longer needed"
    fi
  done <<<"$members"
}

# apply_phase <phase>: server-side apply with pruning in the phase's ApplySet.
apply_phase() {
  local phase=$1 file="$work/$1.json" parent out
  parent=$(applyset_name "$phase")
  prepare "$phase"
  release_orphans "$phase" "$file"
  if (($(count "$file") == 0)); then
    # kubectl cannot apply an empty set: prune the previous members directly.
    local member members
    members=$(applyset_members "$phase") || exit $?
    while read -r member; do
      [[ -z $member ]] && continue
      # shellcheck disable=SC2086
      kc delete $member --ignore-not-found --wait=false >&2 || die "$EXIT_FAILED" "phase $phase: could not prune ${member%% -n *}"
      info "  ${member%% -n *} pruned"
      member_json "$member" | record "$phase" pruned
    done <<<"$members"
    return 0
  fi
  info "phase $phase: $(count "$file") resources"

  # A failed Job keeps failing on reapply: delete it so this run retries it.
  local job ns
  while IFS=$'\t' read -r job ns; do
    if kc get job "$job" -n "$ns" -o json 2>/dev/null |
      jq -e '[.status.conditions // [] | .[] | select(.type == "Failed" and .status == "True")] | length > 0' >/dev/null; then
      info "  job/$job failed before; deleting it to run it again"
      kc delete job "$job" -n "$ns" --cascade=foreground --wait=true >/dev/null ||
        die "$EXIT_FAILED" "could not delete the failed job/$job"
    fi
  done < <(jq -r '.items[] | select(.kind == "Job") | [.metadata.name, .metadata.namespace] | @tsv' "$file")

  # CRDs first, so custom resources of the same phase find their kinds.
  if (($(jq '[.items[] | select(.kind == "CustomResourceDefinition")] | length' "$file") > 0)); then
    jq '.items |= map(select(.kind == "CustomResourceDefinition"))' "$file" >"$work/$phase.crds.json"
    kc apply --server-side --field-manager=nxube ${force_conflicts:+--force-conflicts} -f "$work/$phase.crds.json" >&2 ||
      die "$EXIT_FAILED" "applying the CRDs of phase $phase failed"
    wait_ready "$work/$phase.crds.json" || leave $?
  fi

  # Dry run first: invalid resources and immutable-field changes stop the
  # phase before anything in it changes.
  local imm="" kind name ns field m
  if ! dry_run "$file"; then
    # Nothing is deleted for --recreate unless every rejection is an
    # immutable change.
    imm=$(immutable "$file") || exit $?
    if [[ -z $imm || -s $work/rejected.err ]]; then
      rejected "$phase" "the API server rejected the manifests (server-side dry run); nothing in this phase was applied"
    fi
    if [[ -z $recreate ]]; then
      while IFS=$'\x1f' read -r kind name ns field; do
        info "  $kind/$name${ns:+ -n $ns}: immutable field $field would change"
      done <<<"$imm"
      die "$EXIT_FAILED" "phase $phase: changes to immutable fields need the resources to be recreated; rerun with --recreate to delete and recreate them"
    fi
    while IFS=$'\x1f' read -r kind name ns field; do
      info "  recreating $kind/$name${ns:+ -n $ns} (immutable field $field changed)"
      item_of "$file" "$kind" "$name" "$ns" |
        kc delete -f - --cascade=foreground --wait=true --timeout="$(seconds "$default_timeout")s" >/dev/null ||
        die "$EXIT_FAILED" "could not delete $kind/$name for recreation"
    done <<<"$imm"
    dry_run "$file" || { cat "$work/dryrun.err" >&2; die "$EXIT_FAILED" "phase $phase: still rejected after recreating"; }
  fi

  # Members the apply will prune (retained ones already left the set).
  local -a prunes=()
  local -A keep=()
  local members
  members=$(applyset_members "$phase") || exit $?
  while read -r m; do keep[$m]=1; done < <(member_keys "$file")
  while read -r m; do
    [[ -n $m && -z ${keep[$m]:-} ]] && prunes+=("$m")
  done <<<"$members"

  if ! out=$(KUBECTL_APPLYSET=true kc apply --server-side --field-manager=nxube \
    ${force_conflicts:+--force-conflicts} --applyset="secret/$parent" -n "$namespace" --prune \
    -f "$file" 2>&1); then
    echo "$out" >&2
    if grep -q "conflict" <<<"$out"; then
      die "$EXIT_FAILED" "phase $phase: fields are owned by another field manager; rerun with --force-conflicts to take them over"
    fi
    die "$EXIT_FAILED" "phase $phase: apply failed"
  fi
  printf '%s\n' "$out" | sed 's/^/  /' >&2
  note_job_uids "$file"
  local item
  while read -r item; do
    if [[ -n $imm ]] && jq -e --arg imm "$imm" '[.kind, .metadata.name, .metadata.namespace // ""] as [$k, $n, $ns]
        | $imm | split("\n") | map(split("\u001f")) | any(.[0] == $k and .[1] == $n and .[2] == $ns)' >/dev/null <<<"$item"; then
      record "$phase" recreated <<<"$item"
    else
      record "$phase" applied <<<"$item"
    fi
  done < <(jq -c '.items[]' "$file")
  for m in "${prunes[@]}"; do member_json "$m" | record "$phase" pruned; done
  wait_ready "$file" || leave $?
}

# --- results (D16) --------------------------------------------------------------

# record <phase> <action> <message> < item-json: one result line per resource.
record() {
  jq -c --arg phase "$1" --arg action "$2" --arg message "${3:-}" '{
    group: (if (.apiVersion | contains("/")) then (.apiVersion | split("/")[0]) else "" end),
    kind, namespace: (.metadata.namespace // null), name: .metadata.name,
    phase: $phase, action: $action} + (if $message == "" then {} else {message: $message} end)' >>"$results"
}
# Member strings ("Kind.group/name -n ns") of the items of a phase file.
member_keys() {
  jq -r '.items[] | "\(.kind)\(if (.apiVersion | contains("/")) then "." + (.apiVersion | split("/")[0]) else "" end)/\(.metadata.name)\(if .metadata.namespace then " -n " + .metadata.namespace else "" end)"' "$1"
}
# member_json <member>: {apiVersion-less identity} for record().
member_json() {
  local m=$1 kg name ns=""
  kg=${m%%/*} name=${m#*/}
  if [[ $name == *" -n "* ]]; then ns=${name#* -n }; name=${name%% -n *}; fi
  jq -nc --arg kg "$kg" --arg name "$name" --arg ns "$ns" '
    ($kg | split(".")) as $p
    | {apiVersion: (if ($p | length) > 1 then ($p[1:] | join(".")) + "/v" else "v1" end),
       kind: $p[0], metadata: ({name: $name} + (if $ns == "" then {} else {namespace: $ns} end))}'
}

# --- diff (D6) --------------------------------------------------------------------

# diff_file <name> <file.json>: classify every item (create/change/unchanged)
# and print kubectl's diff. kubectl names its diff files
# [<group>.]<version>.<kind>.<namespace>.<name>; the same key is computed here.
diff_file() {
  local phase=$1 out code key file="$work/$1.diff.json"
  # Work on a copy: recreate candidates are dropped from it, but the
  # caller's file still lists them (for the prune check).
  cp "$2" "$file"
  (($(count "$file") == 0)) && return 0
  # Resources with immutable changes cannot be diffed: report them as recreate.
  if ! dry_run "$file"; then
    local imm kind name ns field
    imm=$(immutable "$file") || exit $?
    [[ -z $imm || -s $work/rejected.err ]] && rejected "$phase" "the API server rejected the manifests"
    while IFS=$'\x1f' read -r kind name ns field; do
      item_of "$file" "$kind" "$name" "$ns" | record "$phase" recreate "immutable field $field changes"
      jq --arg k "$kind" --arg n "$name" --arg ns "$ns" \
        '.items |= map(select((.kind == $k and .metadata.name == $n and (.metadata.namespace // "") == $ns) | not))' \
        "$file" >"$file.tmp" && mv "$file.tmp" "$file"
    done <<<"$imm"
    (($(count "$file") == 0)) && return 0
  fi
  set +e
  out=$(KUBECTL_EXTERNAL_DIFF="diff -u -N" kc diff --server-side --field-manager=nxube \
    ${force_conflicts:+--force-conflicts} -f "$file" 2>"$work/diff.err")
  code=$?
  set -e
  if ((code > 1)); then
    cat "$work/diff.err" >&2
    die "$EXIT_FAILED" "diff of phase $phase failed"
  fi
  [[ -n $out ]] && printf '%s\n' "$out"
  # key -> create|change from the diff headers and the first hunk of each file.
  local -A changed=()
  while read -r key kind; do changed[$key]=$kind; done < <(awk '
    /^diff -u -N / { n = split($NF, parts, "/"); key = parts[n]; first = 1; next }
    /^@@ / && first { print key, ($2 == "-0,0" ? "create" : "change"); first = 0 }' <<<"$out")
  local i n
  n=$(count "$file")
  for ((i = 0; i < n; i++)); do
    key=$(jq -r --argjson i "$i" '.items[$i] | (.apiVersion | split("/")) as $gv
      | (if ($gv | length) == 2 then $gv[0] + "." + $gv[1] else $gv[0] end)
        + ".\(.kind).\(.metadata.namespace // "").\(.metadata.name)"' "$file")
    jq --argjson i "$i" '.items[$i]' "$file" | record "$phase" "${changed[$key]:-unchanged}"
  done
}

# Pending prunes of a phase: members no longer rendered.
diff_prunes() {
  local phase=$1 file=$2 m members
  members=$(applyset_members "$phase") || exit $?
  local -A keep=()
  while read -r m; do keep[$m]=1; done < <(member_keys "$file")
  while read -r m; do
    [[ -z $m || -n ${keep[$m]:-} ]] && continue
    if is_retained "$m"; then
      member_json "$m" | record "$phase" orphan "retained: will be left in place"
    else
      member_json "$m" | record "$phase" prune
    fi
  done <<<"$members"
}

# pending_crds <file.json>...: "group/Kind" of every CRD in these files that
# the server does not serve yet (NotFound; other errors fail with exit 4).
# Call it as `crds=$(pending_crds ...) || exit $?`.
pending_crds() {
  jq -r '.items[] | select(.kind == "CustomResourceDefinition")
    | "\(.metadata.name)\t\(.spec.group)/\(.spec.names.kind)"' "$@" |
    while IFS=$'\t' read -r name gk; do
      if ! kc get crd "$name" -o name >/dev/null 2>"$work/crd.err"; then
        grep -q NotFound "$work/crd.err" || die "$EXIT_FAILED" "could not read crd/$name: $(tail -n 1 "$work/crd.err")"
        echo "$gk"
      fi
    done
}

# split_pending <phase> <file.json> <out.json>: record the custom resources
# whose CRD is pending ($crds) as `create` (they cannot exist yet, and the
# server cannot dry-run them) and write the other items to <out.json>.
split_pending() {
  # shellcheck disable=SC2016 # a jq filter, not shell
  local filter='($crds | split("\n")) as $p
    | ((.apiVersion | split("/") | if length == 2 then .[0] else "" end) + "/" + .kind) as $gk
    | any($p[]; . == $gk)'
  jq -c --arg crds "$crds" ".items[] | select($filter)" "$2" | while read -r item; do
    record "$1" create "its CRD is part of the release and not installed yet" <<<"$item"
  done
  jq --arg crds "$crds" ".items |= map(select($filter | not))" "$2" >"$3"
}

do_diff() {
  local phase ns_exists=1 crds
  kc get namespace "$namespace" -o name >/dev/null 2>&1 || ns_exists=""
  if [[ -z $ns_exists && $(meta .ownsNamespace) != true ]]; then
    die "$EXIT_FAILED" "namespace \`$namespace' does not exist and release \`$release' does not own it"
  fi
  if [[ $(meta .ownsNamespace) == true ]]; then
    prepare namespace
    diff_file namespace "$work/namespace.json"
  fi
  for phase in pre-deploy main post-deploy; do prepare "$phase"; done
  # Custom resources of CRDs that the release installs itself.
  crds=$(pending_crds "$work/pre-deploy.json" "$work/main.json" "$work/post-deploy.json") || exit $?
  for phase in pre-deploy main post-deploy; do
    if (($(count "$work/$phase.json") > 0)); then
      if [[ -n $ns_exists ]]; then
        # Apply adds the ApplySet membership label; add it here too, so
        # it does not show up as a change.
        local id
        id=$(kc get secret "$(applyset_name "$phase")" -n "$namespace" \
          -o jsonpath='{.metadata.labels.applyset\.kubernetes\.io/id}' 2>/dev/null || true)
        if [[ -n $id ]]; then
          jq --arg id "$id" '.items |= map(.metadata.labels["applyset.kubernetes.io/part-of"] = $id)' \
            "$work/$phase.json" >"$work/$phase.labelled.json"
          mv "$work/$phase.labelled.json" "$work/$phase.json"
        fi
        split_pending "$phase" "$work/$phase.json" "$work/$phase.served.json"
        diff_file "$phase" "$work/$phase.served.json"
      else
        # Nothing can exist in a namespace that does not exist yet.
        jq -c '.items[]' "$work/$phase.json" | while read -r item; do record "$phase" create <<<"$item"; done
      fi
    fi
    [[ -n $ns_exists ]] && diff_prunes "$phase" "$work/$phase.json"
  done
  summary
  if jq -se 'any(.[]; .action != "unchanged")' "$results" >/dev/null; then
    leave "$EXIT_CHANGES"
  fi
  exit "$EXIT_OK"
}

# summary: one line per resource that changes, then counts.
summary() {
  jq -sr 'map(select(.action != "unchanged"))[] |
      "\(.action)\t\(.kind)\t\(if .namespace then .namespace + "/" else "" end)\(.name)\t(\(.phase))"' \
    "$results" | column -t -s $'\t' >&2
  jq -sr 'group_by(.action) | map("\(length) \(.[0].action)") | join(", ")
    | if . == "" then "no resources" else . end' "$results" >&2
}

# --- lock (D13) ------------------------------------------------------------------

lock_ns=default
# Names cannot contain dots, so namespace and release cannot run together
# (team-a/web and team/a-web must not share a lock).
lock_name="nxube-lock.$namespace.$release"
lock_duration=60
lock_holder="${USER:-$(id -un 2>/dev/null || echo unknown)}@$(uname -n):$$"
now_micro() { date -u +%Y-%m-%dT%H:%M:%S.%6NZ; }

lock_manifest() {
  jq -n --arg name "$lock_name" --arg ns "$lock_ns" --arg holder "$lock_holder" \
    --arg now "$(now_micro)" --argjson d "$lock_duration" --arg release "$release" '{
      apiVersion: "coordination.k8s.io/v1", kind: "Lease",
      metadata: {name: $name, namespace: $ns, labels: {"nxube.dev/release": $release}},
      spec: {holderIdentity: $holder, leaseDurationSeconds: $d, acquireTime: $now, renewTime: $now}}'
}

# Only one deploy, test or destroy per release at a time. Creating the Lease
# is atomic; a Lease whose renewTime + duration has passed is stale.
acquire_lock() {
  local err lease="" holder since renewed expired attempt
  # The holder may release the Lease between the create and the get: retry.
  for attempt in 1 2 3; do
    if lock_manifest | kc create -f - >/dev/null 2>"$work/lock.err"; then
      lock_acquired
      return 0
    fi
    err=$(cat "$work/lock.err")
    grep -q AlreadyExists <<<"$err" || die "$EXIT_CLUSTER" "could not create lock lease $lock_ns/$lock_name: $err"
    lease=$(kc get lease "$lock_name" -n "$lock_ns" --ignore-not-found -o json) ||
      die "$EXIT_CLUSTER" "could not read lock lease $lock_ns/$lock_name"
    [[ -n $lease ]] && break
  done
  [[ -n $lease ]] || die "$EXIT_LOCKED" "could not take lock lease $lock_ns/$lock_name: other runs keep taking and releasing it ($attempt attempts)"
  holder=$(jq -r '.spec.holderIdentity // "unknown"' <<<"$lease")
  since=$(jq -r '.spec.acquireTime // "unknown time"' <<<"$lease")
  renewed=$(jq -r '.spec.renewTime // .spec.acquireTime // ""' <<<"$lease")
  expired=$(jq -r --argjson now "$(date -u +%s)" '
    ((.spec.renewTime // .spec.acquireTime) | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601)
    + (.spec.leaseDurationSeconds // 60) < $now' <<<"$lease")
  if [[ $expired != true ]]; then
    die "$EXIT_LOCKED" "release \`$release' is locked by $holder since $since (lease $lock_ns/$lock_name); try again when it finishes"
  fi
  if [[ -z $force_unlock ]]; then
    die "$EXIT_LOCKED" "release \`$release' has a stale lock from $holder (acquired $since, last renewed $renewed); if that run is gone, rerun with --force-unlock"
  fi
  warn "removing the stale lock of $holder (acquired $since)"
  kc delete lease "$lock_name" -n "$lock_ns" --ignore-not-found >/dev/null ||
    die "$EXIT_FAILED" "could not remove the stale lock lease $lock_ns/$lock_name"
  lock_manifest | kc create -f - >/dev/null || die "$EXIT_LOCKED" "could not take the lock after removing the stale one"
  lock_acquired
}

# Runs of nxube versions before the dotted lock name take
# nxube-lock-<namespace>-<release>: while such a Lease is live, an older
# version is deploying this release, so this run stops (its own Lease is
# released on exit). A stale one is ignored; one whose times cannot be read
# counts as live. Old names can collide (team-a/web, team/a-web), which only
# makes this check stricter.
check_legacy_lock() {
  local name="nxube-lock-$namespace-$release" lease live holder since
  lease=$(kc get lease "$name" -n "$lock_ns" --ignore-not-found -o json) ||
    die "$EXIT_CLUSTER" "could not read lock lease $lock_ns/$name"
  [[ -z $lease ]] && return 0
  live=$(jq -r --argjson now "$(date -u +%s)" '
    ((.spec.renewTime // .spec.acquireTime) | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601)
    + (.spec.leaseDurationSeconds // 60) >= $now' <<<"$lease" 2>/dev/null) || live=true
  [[ $live == true ]] || return 0
  holder=$(jq -r '.spec.holderIdentity // "unknown"' <<<"$lease")
  since=$(jq -r '.spec.acquireTime // "unknown time"' <<<"$lease")
  die "$EXIT_LOCKED" "release \`$release' is locked by $holder since $since (lease $lock_ns/$name, taken by an older nxube version); try again when it finishes, or, if no such run is going, remove it with \`kubectl delete lease -n $lock_ns $name'"
}

lock_acquired() {
  # Renew in the background; stop and release on exit (only if still ours).
  # The loop stops once this process is gone (even after kill -9), so a
  # killed run's lock goes stale instead of being renewed forever.
  local parent=$$
  (
    while sleep 20; do
      kill -0 "$parent" 2>/dev/null || exit 0
      kc patch lease "$lock_name" -n "$lock_ns" --type=merge \
        -p "{\"spec\":{\"renewTime\":\"$(now_micro)\"}}" >/dev/null 2>&1 || true
    done
  ) &
  renew_pid=$!
  check_legacy_lock
}

release_lock() {
  local holder
  holder=$(kc get lease "$lock_name" -n "$lock_ns" -o jsonpath='{.spec.holderIdentity}' 2>/dev/null || true)
  [[ $holder == "$lock_holder" ]] && kc delete lease "$lock_name" -n "$lock_ns" >/dev/null 2>&1
  return 0
}

# --- actions --------------------------------------------------------------------

do_deploy() {
  ensure_namespace
  local phase
  for phase in pre-deploy main post-deploy; do
    apply_phase "$phase"
  done
  info "release \`$release' deployed"
  if [[ -s $release_dir/NOTES.txt ]]; then
    echo
    cat "$release_dir/NOTES.txt"
  fi
}

# test (D6): apply the test phase in its own ApplySet, await it, report,
# and remove the test resources whatever the outcome.
do_test() {
  kc get namespace "$namespace" -o name >/dev/null 2>&1 ||
    die "$EXIT_FAILED" "namespace \`$namespace' does not exist; deploy the release first"
  prepare test
  local file="$work/test.json" n code=0 parent
  n=$(count "$file")
  if ((n == 0)); then
    info "release \`$release' has no test resources"
    return 0
  fi
  parent=$(applyset_name test)
  info "phase test: $n resources"
  # Jobs and Pods left by an interrupted run would be reapplied unchanged
  # and report their old result: remove them first.
  jq '.items |= map(select(.kind == "Job" or .kind == "Pod"))' "$file" >"$work/test.runs.json"
  if (($(count "$work/test.runs.json") > 0)); then
    kc delete -f "$work/test.runs.json" --ignore-not-found --cascade=foreground --wait=true \
      --timeout="$(seconds "$default_timeout")s" >/dev/null ||
      die "$EXIT_FAILED" "could not remove the test Jobs and Pods of an earlier run"
  fi
  KUBECTL_APPLYSET=true kc apply --server-side --field-manager=nxube --force-conflicts \
    --applyset="secret/$parent" -n "$namespace" --prune -f "$file" >&2 ||
    die "$EXIT_FAILED" "applying the test phase failed"
  note_job_uids "$file"
  wait_ready "$file" || code=$?
  local item
  while read -r item; do
    record test "$([[ $code == 0 ]] && echo passed || echo failed)" <<<"$item"
  done < <(jq -c '.items[]' "$file")
  # Clean up: the test resources, then the ApplySet parent.
  kc delete -f "$file" --ignore-not-found --wait=false >/dev/null || true
  kc delete secret "$parent" -n "$namespace" --ignore-not-found >/dev/null || true
  if ((code == 0)); then
    info "tests of release \`$release' passed"
  else
    info "tests of release \`$release' failed"
  fi
  # Exit here rather than return: called under `||`, the whole function
  # would run with errexit off.
  ((code == 0)) || leave "$code"
}

# --- destroy (D6, D11) ----------------------------------------------------------

confirm_destroy() {
  [[ -n $yes ]] && return 0
  if [[ ! -t 0 ]]; then
    die "$EXIT_USAGE" "destroy needs confirmation: pass --yes when not running interactively"
  fi
  local answer
  read -r -p "Destroy release \`$release' (namespace $namespace, context $active_context)? Type the release name to confirm: " answer ||
    die "$EXIT_USAGE" "not confirmed; nothing was changed"
  [[ $answer == "$release" ]] || die "$EXIT_USAGE" "not confirmed; nothing was changed"
}

# rank <Kind>: position in the apply order (unknown kinds in between).
rank() {
  jq -r --arg k "$1" '(.kindOrder | index($k)) // ((.lastKinds | index($k)) | if . then 1000 + . else 500 end)' \
    "$release_dir/release.json"
}

# run_phase_and_remove <phase>: apply a destroy phase, await it, delete it.
run_phase_and_remove() {
  local phase=$1 file="$work/$1.json" parent code=0
  prepare "$phase"
  (($(count "$file") == 0)) && return 0
  parent=$(applyset_name "$phase")
  info "phase $phase: $(count "$file") resources"
  KUBECTL_APPLYSET=true kc apply --server-side --field-manager=nxube --force-conflicts \
    --applyset="secret/$parent" -n "$namespace" --prune -f "$file" >&2 ||
    die "$EXIT_FAILED" "applying phase $phase failed"
  note_job_uids "$file"
  wait_ready "$file" || code=$?
  kc delete -f "$file" --ignore-not-found --wait=true >/dev/null || true
  kc delete secret "$parent" -n "$namespace" --ignore-not-found >/dev/null || true
  ((code == 0)) || die "$code" "phase $phase failed; the release was not destroyed further"
}

do_destroy() {
  confirm_destroy
  local ns_exists=1 phase m kind retained_in_ns=""
  kc get namespace "$namespace" -o name >/dev/null 2>&1 || ns_exists=""
  if [[ -n $ns_exists ]]; then
    # Members of every ApplySet, listed before anything changes.
    local -a members=()
    local listed
    for phase in test post-deploy main pre-deploy; do
      listed=$(applyset_members "$phase") || exit $?
      while read -r m; do
        [[ -z $m ]] && continue
        kind=${m%%/*}
        kind=${kind%%.*}
        members+=("$phase"$'\t'"$(rank "$kind")"$'\t'"$m")
      done <<<"$listed"
    done
    run_phase_and_remove pre-destroy
    # Deletion order: latest phase first, then reverse kind order.
    local line
    for line in "${members[@]}"; do printf '%s\n' "$line"; done |
      awk -F'\t' 'BEGIN { split("test post-deploy main pre-deploy", order, " "); for (i in order) pos[order[i]] = i }
        { print pos[$1] "\t" $0 }' | sort -t$'\t' -k1,1n -k3,3nr | cut -f2- >"$work/destroy-order.tsv" ||
      die "$EXIT_FAILED" "could not order the release's resources for deletion"
    while IFS=$'\t' read -r phase _ m; do
      if is_retained "$m"; then
        # shellcheck disable=SC2086
        kc label $m applyset.kubernetes.io/part-of- >/dev/null || true
        info "  ${m%% -n *} retained"
        member_json "$m" | record "$phase" retained
        [[ $m == *" -n $namespace" ]] && retained_in_ns=1
        continue
      fi
      # shellcheck disable=SC2086
      if kc delete $m --ignore-not-found --wait=true --timeout="$(seconds "$default_timeout")s" >/dev/null; then
        info "  ${m%% -n *} deleted"
        member_json "$m" | record "$phase" deleted
      else
        member_json "$m" | record "$phase" failed "delete failed"
        die "$EXIT_FAILED" "could not delete ${m%% -n *}"
      fi
    done <"$work/destroy-order.tsv"

    run_phase_and_remove post-destroy
    for phase in "${PHASES[@]}"; do
      kc delete secret "$(applyset_name "$phase")" -n "$namespace" --ignore-not-found >/dev/null || true
    done
  fi

  # The owned namespace goes last, and only if it is labelled as ours.
  if [[ -n $ns_exists && $(meta .ownsNamespace) == true ]]; then
    local owner
    owner=$(kc get namespace "$namespace" -o jsonpath='{.metadata.labels.nxube\.dev/release}') ||
      die "$EXIT_FAILED" "could not read namespace $namespace"
    if [[ -n ${retained_in_ns:-} ]]; then
      warn "namespace $namespace holds retained resources; leaving it"
    elif [[ $owner == "$release" ]]; then
      kc delete namespace "$namespace" --wait=true --timeout="$(seconds "$default_timeout")s" >/dev/null ||
        die "$EXIT_FAILED" "could not delete namespace $namespace"
      info "  namespace/$namespace deleted"
    else
      warn "namespace $namespace is not labelled nxube.dev/release=$release; leaving it"
    fi
  fi
  info "release \`$release' destroyed"
}

# --- validate (D16) -------------------------------------------------------------

do_validate() {
  local f files=() ns_exists=1 failed=0 i n item phase crds
  kc get namespace "$namespace" -o name >/dev/null 2>&1 || ns_exists=""
  for f in namespace "${PHASES[@]}"; do
    prepare "$f"
    files+=("$work/$f.json")
  done
  crds=$(pending_crds "${files[@]}") || exit $?
  for f in namespace "${PHASES[@]}"; do
    phase=$f
    n=$(count "$work/$f.json")
    for ((i = 0; i < n; i++)); do
      item=$(jq -c --argjson i "$i" '.items[$i]' "$work/$f.json")
      local gk ns
      gk=$(jq -r '"\(.apiVersion | split("/") | if length == 2 then .[0] else "" end)/\(.kind)"' <<<"$item")
      ns=$(jq -r '.metadata.namespace // ""' <<<"$item")
      if [[ -n $crds ]] && grep -qxF "$gk" <<<"$crds"; then
        record "$phase" skipped "its CRD is part of the release and not installed yet" <<<"$item"
        continue
      fi
      if [[ -z $ns_exists && $ns == "$namespace" ]]; then
        record "$phase" skipped "namespace $namespace does not exist yet" <<<"$item"
        continue
      fi
      if kc apply --server-side --dry-run=server --field-manager=nxube --force-conflicts \
        -f - <<<"$item" >/dev/null 2>"$work/validate.err"; then
        record "$phase" valid <<<"$item"
      elif immutable_fields "$work/validate.err" >/dev/null; then
        record "$phase" recreate "immutable field changes; deploy needs --recreate" <<<"$item"
      else
        record "$phase" invalid "$(sed 's/^Error from server ([A-Za-z]*): //' "$work/validate.err" | tr '\n' ' ')" <<<"$item"
        failed=1
      fi
    done
  done
  jq -sr '.[] | select(.action != "valid") |
    "\(.action)\t\(.kind)\t\(if .namespace then .namespace + "/" else "" end)\(.name)\t(\(.phase))\t\(.message // "")"' \
    "$results" | column -t -s $'\t' >&2
  jq -sr 'group_by(.action) | map("\(length) \(.[0].action)") | join(", ")
    | if . == "" then "no resources" else . end' "$results" >&2
  if ((failed)); then
    die "$EXIT_FAILED" "release \`$release' would be rejected by the API server"
  fi
}

case $action in
  deploy | test | destroy) acquire_lock ;;
esac

case $action in
  deploy) do_deploy ;;
  validate) do_validate ;;
  destroy) do_destroy ;;
  test) do_test ;;
  diff) do_diff ;;
  *) die "$EXIT_USAGE" "\`$action' is not implemented yet" ;;
esac
