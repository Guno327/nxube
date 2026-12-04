# shellcheck shell=bash
# nxube deployment apps (design D6, D13-D17). One script for every action:
#   nxube-app <diff|validate|deploy|test|destroy> [options]
# NXUBE_RELEASE_DIR is the release's render output (set by the per-release
# wrapper). Runs only pinned tools from its closure; never calls nix.

readonly EXIT_OK=0 EXIT_CHANGES=1 EXIT_USAGE=2 EXIT_CLUSTER=3 EXIT_FAILED=4 EXIT_TIMEOUT=5 EXIT_LOCKED=6 EXIT_CONTEXT=7
export EXIT_OK EXIT_CHANGES EXIT_FAILED EXIT_TIMEOUT EXIT_LOCKED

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
  --timeout DURATION   readiness timeout per phase, e.g. 5m (default: release setting)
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

die() {
  local code=$1
  shift
  echo "nxube: $*" >&2
  exit "$code"
}
warn() { echo "nxube: warning: $*" >&2; }
info() { echo "$*" >&2; }

# --- workspace and manifests -------------------------------------------------------

# Private scratch space for resolved manifests (they may hold secrets): tmpfs
# when available, mode 700, removed on exit.
work=$(mktemp -d "${XDG_RUNTIME_DIR:-$([[ -d /dev/shm && -w /dev/shm ]] && echo /dev/shm || echo "${TMPDIR:-/tmp}")}/nxube.XXXXXX")
chmod 700 "$work"
trap 'rm -rf "$work"' EXIT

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
      [[ -v $var ]] || die "$EXIT_FAILED" "environment variable $var (referenced by nxube.secretRef) is not set"
      printf '%s' "${!var}" >"$work/secret.$n"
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
    --kubeconfig) kubeconfig=${2:?--kubeconfig needs a file}; shift 2 ;;
    --context) context=${2:?--context needs a name}; shift 2 ;;
    --output) output=${2:?--output needs text or json}; shift 2 ;;
    --timeout) timeout=${2:?--timeout needs a duration}; shift 2 ;;
    --force-conflicts) force_conflicts=1; shift ;;
    --recreate) recreate=1; shift ;;
    --force-unlock) force_unlock=1; shift ;;
    --yes) yes=1; shift ;;
    -h | --help) usage; exit "$EXIT_OK" ;;
    *) usage >&2; die "$EXIT_USAGE" "unknown option \`$1'" ;;
  esac
done
[[ $output == text || $output == json ]] || die "$EXIT_USAGE" "--output must be text or json"
export force_conflicts recreate force_unlock yes timeout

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

ipv4_to_int() {
  local a b c d
  IFS=. read -r a b c d <<<"$1"
  echo $(((a << 24) + (b << 16) + (c << 8) + d))
}
is_ipv4() { [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; }

# Does NO_PROXY ($2) cover host $1? Entries: "*", CIDR, exact host or IP,
# and domain suffixes (".example.com" or "example.com" match subdomains).
no_proxy_matches() {
  local host=$1 entry net bits mask
  local -a entries
  IFS=, read -ra entries <<<"$2"
  for entry in "${entries[@]}"; do
    entry=${entry//[[:space:]]/}
    [[ -z $entry ]] && continue
    [[ $entry == "*" ]] && return 0
    if [[ $entry == */* ]]; then
      net=${entry%/*} bits=${entry#*/}
      if is_ipv4 "$host" && is_ipv4 "$net" && [[ $bits =~ ^[0-9]+$ ]] && ((bits <= 32)); then
        mask=$(((0xFFFFFFFF << (32 - bits)) & 0xFFFFFFFF))
        if ((($(ipv4_to_int "$host") & mask) == ($(ipv4_to_int "$net") & mask))); then return 0; fi
      fi
      continue
    fi
    [[ $entry != \[* ]] && entry=${entry%:*}
    entry=${entry#\*}
    [[ $host == "$entry" || $host == "${entry#.}" ]] && return 0
    [[ $entry == .* && $host == *"$entry" ]] && return 0
    [[ $entry != .* && $host == *".$entry" ]] && return 0
  done
  return 1
}

server=$(kc config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null || true)
api_host=${server#*://}
api_host=${api_host%%/*}
if [[ $api_host == \[* ]]; then api_host=${api_host%%]*}; api_host=${api_host#[}; else api_host=${api_host%:*}; fi
proxy=${HTTPS_PROXY:-${https_proxy:-}}
if [[ -n $proxy && -n $api_host ]] && ! no_proxy_matches "$api_host" "${NO_PROXY:-${no_proxy:-}}"; then
  warn "HTTPS_PROXY is set and the API server host \`$api_host' is not matched by NO_PROXY: requests to the API server will go through the proxy"
fi

# --- connection -----------------------------------------------------------------

if ! kc version --request-timeout=15s -o json >/dev/null 2>"${TMPDIR:-/tmp}/nxube-version.$$"; then
  msg=$(tail -n 1 "${TMPDIR:-/tmp}/nxube-version.$$")
  rm -f "${TMPDIR:-/tmp}/nxube-version.$$"
  die "$EXIT_CLUSTER" "cannot reach the API server ${server:-of context $active_context}: $msg"
fi
rm -f "${TMPDIR:-/tmp}/nxube-version.$$"

info "nxube: $action release \`$release' (namespace $namespace, context $active_context)"
die "$EXIT_USAGE" "\`$action' is not implemented yet"
