#!/usr/bin/env bash
set -Euo pipefail

CASE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export CASE_ROOT

source "$CASE_ROOT/lib/common.sh"
source "$CASE_ROOT/lib/ui.sh"
source "$CASE_ROOT/lib/state.sh"
source "$CASE_ROOT/lib/secrets.sh"
source "$CASE_ROOT/lib/registry.sh"
source "$CASE_ROOT/lib/providers.sh"
source "$CASE_ROOT/lib/models.sh"
source "$CASE_ROOT/lib/compat.sh"
source "$CASE_ROOT/lib/harness.sh"
source "$CASE_ROOT/lib/adapters/claude.sh"
source "$CASE_ROOT/lib/adapters/opencode.sh"
source "$CASE_ROOT/lib/adapters/codex.sh"
source "$CASE_ROOT/lib/adapters/gemini.sh"
source "$CASE_ROOT/lib/config_engine.sh"
source "$CASE_ROOT/lib/launch.sh"
source "$CASE_ROOT/lib/diagnostics.sh"
source "$CASE_ROOT/lib/dashboard.sh"

DATA_DIR_OVERRIDE=""
CASE_ARGS=()

parse_global_args() {
  while (($# > 0)); do
    case "$1" in
      --yes|-y) CASE_YES=1; shift ;;
      --dry-run) CASE_DRY_RUN=1; shift ;;
      --no-color) CASE_NO_COLOR=1; shift ;;
      --debug) CASE_DEBUG=1; shift ;;
      --ui)
        [[ $# -ge 2 ]] || die "--ui requires a value" 2
        CASE_UI_MODE="$2"
        shift 2
        ;;
      --data-dir)
        [[ $# -ge 2 ]] || die "--data-dir requires a path" 2
        DATA_DIR_OVERRIDE="$2"
        shift 2
        ;;
      --version|-V)
        printf '%s %s\n' "$CASE_NAME" "$CASE_VERSION"
        exit 0
        ;;
      --help|-h)
        case_help
        exit 0
        ;;
      --)
        shift
        break
        ;;
      -*)
        die "Unknown option: $1 (try --help)" 2
        ;;
      *)
        break
        ;;
    esac
  done
  if [[ -n "$DATA_DIR_OVERRIDE" ]]; then
    CASE_DATA_DIR="$DATA_DIR_OVERRIDE"
    CASE_STATE_FILE="$CASE_DATA_DIR/state.json"
    CASE_SECRETS_DIR="$CASE_DATA_DIR/secrets"
    CASE_GENERATED_DIR="$CASE_DATA_DIR/generated"
    CASE_LOCK_FILE="$CASE_DATA_DIR/.state.lock"
  fi
  case_refresh_colors
  CASE_ARGS=("$@")
}

cmd_configure() {
  local harness="${1:-}"
  local provider="${2:-}"
  if [[ -z "$harness" ]]; then
    dashboard_configure
    return
  fi
  registry_harness_exists "$harness" || die "Unknown harness: $harness" 2
  if [[ -z "$provider" ]]; then
    local providers_file p_line
    providers_file="$(mktemp "${TMPDIR:-/tmp}/case-providers.XXXXXX")"
    harness_provider_choices "$harness" 0 >"$providers_file"
    [[ -s "$providers_file" ]] || { rm -f "$providers_file"; die "No compatible providers for $harness" 1; }
    p_line="$(ui_select_file "Provider for $harness" "$providers_file")" || { rm -f "$providers_file"; return 1; }
    rm -f "$providers_file"
    provider="$(cut -f1 <<<"$p_line")"
  fi
  registry_provider_exists "$provider" || die "Unknown provider: $provider" 2
  local status
  status="$(compat_status "$harness" "$provider" 0 | cut -f1)"
  [[ "$status" == "unsupported" ]] && die "Provider '$provider' is unsupported for '$harness'" 1
  local style
  style="$(provider_style_for_harness "$provider" "$harness" 2>/dev/null || true)"
  if ! provider_configured "$provider"; then
    provider_configure "$provider" "" "" "$style" || return 1
    provider_test "$provider" || log_warn "Connection test did not pass"
    models_discover "$provider" >/dev/null || true
  fi
  if ! provider_has_key "$provider"; then
    log_warn "Provider '$provider' has no stored credential"
  fi
  models_select "$provider" >/dev/null || true
  models_choose_active "$harness" "$provider" || return 1
  compat_validate "$harness" "$provider" 0 || return 1
  local cfg
  cfg="$(config_generate "$harness")" || return 1
  log_success "Generated configuration: $cfg"
  config_assert_no_secret "$harness" || return 1
}

cmd_launch() {
  local harness="${1:-}"
  if [[ -z "$harness" ]]; then
    dashboard_launch
    return
  fi
  shift
  launch_harness "$harness" "$@"
}

cmd_providers() {
  local action="${1:-list}"
  shift || true
  case "$action" in
    list|ls) provider_list ;;
    configure)
      local id="${1:-}"
      [[ -n "$id" ]] || die "Usage: case.sh providers configure <id> [options]" 2
      shift || true
      local base="" style="" headers="" responses="" key="" key_stdin=0 no_key=0
      while (($# > 0)); do
        case "$1" in
          --base-url) base="$2"; shift 2 ;;
          --style) style="$2"; shift 2 ;;
          --headers) headers="$2"; shift 2 ;;
          --responses) responses="$2"; shift 2 ;;
          --key-stdin) key_stdin=1; shift ;;
          --no-key) no_key=1; shift ;;
          *) die "Unknown provider configure option: $1" 2 ;;
        esac
      done
      if [[ "$key_stdin" == "1" ]]; then
        key="$(cat)"
        [[ -n "$key" ]] || die "No credential received on stdin" 2
      fi
      if [[ "$no_key" == "1" ]]; then
        key=""
        CASE_NO_KEY_PROMPT=1
      fi
      provider_configure "$id" "$key" "$base" "$style" "$headers" "$responses"
      CASE_NO_KEY_PROMPT=0
      ;;
    test)
      local id="${1:-}"
      [[ -n "$id" ]] || die "Usage: case.sh providers test <id>" 2
      provider_test "$id"
      ;;
    remove|rm)
      local id="${1:-}"
      [[ -n "$id" ]] || die "Usage: case.sh providers remove <id>" 2
      provider_remove "$id"
      ;;
    set-tool-call)
      local id="${1:-}"
      local value="${2:-unknown}"
      [[ -n "$id" ]] || die "Usage: case.sh providers set-tool-call <id> <yes|no|unknown>" 2
      case "$value" in
        yes|true) value="true" ;;
        no|false) value="false" ;;
        *) value="unknown" ;;
      esac
      state_provider_set_field "$id" tool_call "$value"
      log_success "Tool-calling capability for '$id' set to '$value'"
      ;;
    *)
      die "Unknown providers action: $action" 2
      ;;
  esac
}

cmd_models() {
  local action="${1:-list}"
  shift || true
  case "$action" in
    list|ls)
      local id="${1:-}"
      [[ -n "$id" ]] || die "Usage: case.sh models list <provider>" 2
      models_list "$id"
      ;;
    discover)
      local id="${1:-}"
      [[ -n "$id" ]] || die "Usage: case.sh models discover <provider>" 2
      models_discover "$id" >/dev/null
      ;;
    select)
      local id="${1:-}"
      [[ -n "$id" ]] || die "Usage: case.sh models select <provider>" 2
      models_select "$id"
      ;;
    add)
      local id="${1:-}"
      local model="${2:-}"
      [[ -n "$id" && -n "$model" ]] || die "Usage: case.sh models add <provider> <model-id>" 2
      models_add "$id" "$model" >/dev/null
      ;;
    set-selected)
      local id="${1:-}"
      shift || true
      [[ -n "$id" ]] || die "Usage: case.sh models set-selected <provider> <model...>" 2
      models_set_selected "$id" "$@"
      ;;
    *)
      die "Unknown models action: $action" 2
      ;;
  esac
}

cmd_secrets() {
  local action="${1:-status}"
  shift || true
  case "$action" in
    set)
      local id="${1:-}"
      [[ -n "$id" ]] || die "Usage: case.sh secrets set <provider>" 2
      local key
      if [[ "$CASE_NONINTERACTIVE" == "1" || ! -t 0 ]]; then
        key="$(cat)"
      else
        key="$(ui_password "API key for $id")"
      fi
      [[ -n "$key" ]] || die "No credential provided" 2
      secret_set "$id" "$key"
      log_success "Credential stored for '$id'"
      ;;
    delete|rm)
      local id="${1:-}"
      [[ -n "$id" ]] || die "Usage: case.sh secrets delete <provider>" 2
      secret_delete "$id" || true
      log_success "Credential removed for '$id'"
      ;;
    status)
      local p backend
      for p in $(registry_provider_ids); do
        if provider_has_key "$p"; then
          backend="$(secret_backend_for "$p")"
          printf '%-22s %s\n' "$p" "$backend"
        fi
      done
      ;;
    *)
      die "Unknown secrets action: $action" 2
      ;;
  esac
}

cmd_profiles() {
  local action="${1:-show}"
  shift || true
  case "$action" in
    set)
      local h="${1:-}"
      local p="${2:-}"
      local m="${3:-}"
      local small="${4:-}"
      [[ -n "$h" && -n "$p" && -n "$m" ]] || die "Usage: case.sh profiles set <harness> <provider> <model> [small-model]" 2
      registry_harness_exists "$h" || die "Unknown harness: $h" 2
      registry_provider_exists "$p" || die "Unknown provider: $p" 2
      model_id_valid "$m" || die "Invalid model ID: $m" 2
      [[ -z "$small" ]] || model_id_valid "$small" || die "Invalid small model ID: $small" 2
      state_provider_ensure "$p" "$(registry_provider_name "$p")"
      state_provider_selected_add "$p" "$m"
      [[ -n "$small" ]] && state_provider_selected_add "$p" "$small"
      state_harness_set_profile "$h" "$p" "$m" "$small"
      log_success "Profile set: $h -> $p/$m${small:+ (small: $small)}"
      ;;
    show)
      status_show
      ;;
    clear)
      local h="${1:-}"
      [[ -n "$h" ]] || die "Usage: case.sh profiles clear <harness>" 2
      state_harness_clear "$h"
      log_success "Profile cleared for '$h'"
      ;;
    *)
      die "Unknown profiles action: $action" 2
      ;;
  esac
}

cmd_config() {
  local action="${1:-generate}"
  shift || true
  case "$action" in
    generate)
      local h="${1:-}"
      [[ -n "$h" ]] || die "Usage: case.sh config generate <harness>" 2
      config_generate "$h" >/dev/null
      log_success "Configuration generated for '$h'"
      ;;
    show)
      local h="${1:-}"
      [[ -n "$h" ]] || die "Usage: case.sh config show <harness>" 2
      config_show "$h"
      ;;
    validate)
      local h="${1:-}"
      [[ -n "$h" ]] || die "Usage: case.sh config validate <harness>" 2
      config_validate "$h"
      ;;
    clean)
      local h="${1:-}"
      [[ -n "$h" ]] || die "Usage: case.sh config clean <harness>" 2
      config_clean "$h"
      ;;
    *)
      die "Unknown config action: $action" 2
      ;;
  esac
}

main() {
  parse_global_args "$@"
  local -a args=("${CASE_ARGS[@]}")
  check_runtime
  case_init_dirs || die "Cannot initialize application directories" 1
  state_init || die "Cannot initialize state" 1
  registry_validate || die "Registry validation failed" 1
  local cmd="${args[0]:-dashboard}"
  local -a rest=()
  if ((${#args[@]} > 1)); then
    rest=("${args[@]:1}")
  fi
  case "$cmd" in
    dashboard) dashboard ;;
    configure) cmd_configure "${rest[@]}" ;;
    launch) cmd_launch "${rest[@]}" ;;
    status) status_show ;;
    harnesses)
      local sub="${rest[0]:-list}"
      [[ "$sub" == "list" || "$sub" == "ls" ]] || die "Usage: case.sh harnesses list" 2
      harness_list
      ;;
    providers) cmd_providers "${rest[@]}" ;;
    models) cmd_models "${rest[@]}" ;;
    profiles) cmd_profiles "${rest[@]}" ;;
    secrets) cmd_secrets "${rest[@]}" ;;
    compat)
      local h="" p="" probe=0
      local arg
      for arg in "${rest[@]}"; do
        case "$arg" in
          --probe) probe=1 ;;
          *) if [[ -z "$h" ]]; then h="$arg"; elif [[ -z "$p" ]]; then p="$arg"; fi ;;
        esac
      done
      if [[ -n "$h" && -n "$p" ]]; then
        compat_explain "$h" "$p"
      else
        compat_matrix "$h" "$p" "$probe"
      fi
      ;;
    diagnose|doctor) diagnose ;;
    security-check) security_check ;;
    config) cmd_config "${rest[@]}" ;;
    logs)
      local n="${rest[0]:-80}"
      logs_tail "$n"
      ;;
    reset-state)
      if case_confirm "Reset Case CLI state? Credentials are not deleted." "n"; then
        state_reset
        log_success "State reset"
      fi
      ;;
    version) printf '%s %s\n' "$CASE_NAME" "$CASE_VERSION" ;;
    help|-h|--help) case_help ;;
    *) die "Unknown command: $cmd (try --help)" 2 ;;
  esac
}

main "$@"
