#!/usr/bin/env bash

CASE_NAME="Case CLI"
CASE_VERSION="1.0.0"
CASE_ROOT="${CASE_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CASE_CONFIG_DIR="${CASE_CONFIG_DIR:-$CASE_ROOT/config}"
CASE_DATA_DIR="${CASE_DATA_DIR:-$CASE_ROOT/data}"
CASE_LOG_DIR="${CASE_LOG_DIR:-$CASE_ROOT/logs}"
CASE_STATE_FILE="${CASE_STATE_FILE:-$CASE_DATA_DIR/state.json}"
CASE_SECRETS_DIR="${CASE_SECRETS_DIR:-$CASE_DATA_DIR/secrets}"
CASE_GENERATED_DIR="${CASE_GENERATED_DIR:-$CASE_DATA_DIR/generated}"
CASE_LOCK_FILE="${CASE_LOCK_FILE:-$CASE_DATA_DIR/.state.lock}"
CASE_LOG_FILE="${CASE_LOG_FILE:-$CASE_LOG_DIR/case.log}"
CASE_UI_MODE="${CASE_UI_MODE:-auto}"
CASE_YES="${CASE_YES:-0}"
CASE_DRY_RUN="${CASE_DRY_RUN:-0}"
CASE_DEBUG="${CASE_DEBUG:-0}"
CASE_NO_COLOR="${CASE_NO_COLOR:-0}"
CASE_NONINTERACTIVE="${CASE_NONINTERACTIVE:-0}"
CASE_HTTP_TIMEOUT="${CASE_HTTP_TIMEOUT:-30}"
CASE_CURL_BIN="${CASE_CURL_BIN:-curl}"

 case_refresh_colors() {
if [[ -t 2 && "$CASE_NO_COLOR" != "1" ]]; then
  CASE_C_RESET=$'\033[0m'
  CASE_C_BOLD=$'\033[1m'
  CASE_C_DIM=$'\033[2m'
  CASE_C_RED=$'\033[31m'
  CASE_C_GREEN=$'\033[32m'
  CASE_C_YELLOW=$'\033[33m'
  CASE_C_BLUE=$'\033[34m'
  CASE_C_MAGENTA=$'\033[35m'
  CASE_C_CYAN=$'\033[36m'
else
  CASE_C_RESET=""
  CASE_C_BOLD=""
  CASE_C_DIM=""
  CASE_C_RED=""
  CASE_C_GREEN=""
  CASE_C_YELLOW=""
  CASE_C_BLUE=""
  CASE_C_MAGENTA=""
  CASE_C_CYAN=""
fi
}
case_refresh_colors

case_now() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

case_log_write() {
  local level="$1"
  shift
  local msg="$*"
  if [[ "$CASE_DEBUG" == "1" || "$level" == "ERROR" || "$level" == "WARN" ]]; then
    mkdir -p "$CASE_LOG_DIR" 2>/dev/null || true
    printf '%s [%s] %s\n' "$(case_now)" "$level" "$msg" >>"$CASE_LOG_FILE" 2>/dev/null || true
  fi
}

log_debug() {
  case_log_write DEBUG "$@"
  if [[ "$CASE_DEBUG" == "1" ]]; then
    printf '%s[debug]%s %s\n' "$CASE_C_DIM" "$CASE_C_RESET" "$*" >&2
  fi
}

log_info() {
  case_log_write INFO "$@"
  printf '%s[info]%s %s\n' "$CASE_C_BLUE" "$CASE_C_RESET" "$*" >&2
}

log_warn() {
  case_log_write WARN "$@"
  printf '%s[warn]%s %s\n' "$CASE_C_YELLOW" "$CASE_C_RESET" "$*" >&2
}

log_error() {
  case_log_write ERROR "$@"
  printf '%s[error]%s %s\n' "$CASE_C_RED" "$CASE_C_RESET" "$*" >&2
}

log_success() {
  case_log_write INFO "$@"
  printf '%s[ok]%s %s\n' "$CASE_C_GREEN" "$CASE_C_RESET" "$*" >&2
}

die() {
  local code="${2:-1}"
  log_error "$1"
  exit "$code"
}

have() {
  command -v "$1" >/dev/null 2>&1
}

is_tty() {
  [[ -t 0 && -t 1 ]]
}

trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

sanitize_id() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9._-' '-' | sed 's/--*/-/g; s/^-//; s/-$//'
}

url_join() {
  local base="${1%/}"
  local path="$2"
  if [[ -z "$path" ]]; then
    printf '%s' "$base"
  elif [[ "$path" == /* ]]; then
    printf '%s%s' "$base" "$path"
  else
    printf '%s/%s' "$base" "$path"
  fi
}

json_valid() {
  jq -e . "$1" >/dev/null 2>&1
}

json_valid_string() {
  printf '%s' "$1" | jq -e . >/dev/null 2>&1
}

json_get_file() {
  local file="$1"
  local filter="$2"
  jq -r "$filter" "$file" 2>/dev/null
}

json_quote() {
  printf '%s' "$1" | jq -Rs .
}

toml_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  printf '%s' "$s"
}

case_init_dirs() {
  mkdir -p "$CASE_DATA_DIR" "$CASE_LOG_DIR" "$CASE_GENERATED_DIR" "$CASE_SECRETS_DIR" 2>/dev/null || {
    log_error "Cannot create application directories under $CASE_DATA_DIR"
    return 1
  }
  chmod 700 "$CASE_DATA_DIR" "$CASE_SECRETS_DIR" 2>/dev/null || true
  chmod 755 "$CASE_LOG_DIR" "$CASE_GENERATED_DIR" 2>/dev/null || true
}

atomic_write() {
  local dest="$1"
  local mode="${2:-600}"
  local dir tmp
  dir="$(dirname "$dest")"
  mkdir -p "$dir" || return 1
  tmp="$(mktemp "$dir/.case-tmp.XXXXXX")" || return 1
  cat >"$tmp" || { rm -f "$tmp"; return 1; }
  chmod "$mode" "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$dest" || { rm -f "$tmp"; return 1; }
}

backup_file() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  local dir base stamp dest
  dir="$(dirname "$file")"
  base="$(basename "$file")"
  stamp="$(date +%Y%m%d-%H%M%S)"
  dest="$dir/$base.case-backup-$stamp"
  cp -p "$file" "$dest" || return 1
  chmod 600 "$dest" 2>/dev/null || true
  printf '%s' "$dest"
}

require_tools() {
  local missing=()
  local tool
  for tool in "$@"; do
    have "$tool" || missing+=("$tool")
  done
  if ((${#missing[@]} > 0)); then
    log_error "Missing required command(s): ${missing[*]}"
    log_error "Install them with: sudo apt-get install -y ${missing[*]}"
    return 1
  fi
}

check_runtime() {
  if ((BASH_VERSINFO[0] < 4)); then
    die "Bash 4.0 or newer is required (found $BASH_VERSION)"
  fi
  require_tools curl jq || die "Required runtime dependencies are missing" 3
}

case_confirm() {
  local prompt="$1"
  local default="${2:-n}"
  if [[ "$CASE_YES" == "1" ]]; then
    return 0
  fi
  if [[ "$CASE_NONINTERACTIVE" == "1" || ! -t 0 ]]; then
    [[ "$default" == "y" ]]
    return
  fi
  local suffix="[y/N]"
  [[ "$default" == "y" ]] && suffix="[Y/n]"
  local answer
  read -r -p "$prompt $suffix " answer || return 1
  answer="$(trim "$answer")"
  if [[ -z "$answer" ]]; then
    [[ "$default" == "y" ]]
    return
  fi
  [[ "${answer,,}" == "y" || "${answer,,}" == "yes" ]]
}

case_pause() {
  if [[ "$CASE_NONINTERACTIVE" == "1" || ! -t 0 ]]; then
    return 0
  fi
  read -r -s -n 1 -p "Press any key to continue..." _ || true
  printf '\n' >&2
}

redact_secret() {
  local s="$1"
  if [[ -z "$s" ]]; then
    printf ''
  elif ((${#s} <= 8)); then
    printf '***'
  else
    printf '%s...%s' "${s:0:4}" "${s: -4}"
  fi
}

path_permissions_secure() {
  local file="$1"
  [[ -e "$file" ]] || return 0
  local perms
  perms="$(stat -c '%a' "$file" 2>/dev/null || stat -f '%Lp' "$file" 2>/dev/null || echo 000)"
  local last="${perms: -2}"
  [[ "$last" == "00" ]]
}

ensure_secure_file() {
  local file="$1"
  [[ -e "$file" ]] || return 0
  chmod 600 "$file" 2>/dev/null || true
}

case_on_error() {
  local code=$?
  local line="${1:-?}"
  log_debug "command failed (exit $code) at line $line"
  return "$code"
}

case_help() {
  cat <<'EOF'
Case CLI - AI coding harness and model provider control center

Usage:
  case.sh [global-options] [command] [arguments]

Commands:
  dashboard                     Interactive dashboard (default)
  configure [harness] [provider] Configure a harness/provider/model profile
  launch [harness] [args...]    Launch a configured harness
  status                        Show current configuration status
  harnesses list                List detected coding harnesses
  providers list                List providers and configuration state
  providers configure <id>      Configure provider endpoint and API key
  providers test <id>           Test provider connectivity/model listing
  providers remove <id>         Remove provider configuration and credential
  models discover <provider>    Discover and cache provider models
  models select <provider>      Interactively select models
  models add <provider> <id>    Manually register a model ID
  models list <provider>        List cached/selected models
  profiles set <h> <p> <model> [small]
                                Set a harness profile non-interactively
  profiles show                 Show harness profiles
  profiles clear <harness>      Clear a harness profile
  compat [harness] [provider]   Show compatibility matrix
  diagnose                      Run diagnostics
  security-check                Audit local secret/config permissions
  config generate <harness>     Generate isolated harness configuration
  config show <harness>         Show generated configuration
  logs [n]                      Show recent log lines
  version                       Print version
  help                          Print this help

Global options:
  --yes, -y                     Assume yes for confirmation prompts
  --dry-run                     Do not launch or modify user configuration
  --no-color                    Disable ANSI colors
  --debug                       Enable debug logging
  --ui <auto|raw|gum|fzf>       Select terminal UI backend
  --data-dir <path>             Override runtime data directory
  --version, -V                 Print version
  --help, -h                    Print this help
EOF
}

shell_quote() {
  local s="$1"
  s="${s//\'/\'\\\'\'}"
  printf "'%s'" "$s"
}

url_ensure_v1() {
  local url="${1%/}"
  if [[ "$url" == */v1 ]]; then
    printf '%s' "$url"
  else
    printf '%s/v1' "$url"
  fi
}
