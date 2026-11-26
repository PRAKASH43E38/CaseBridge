#!/usr/bin/env bash

diagnostics_failures=0

diag_ok() {
  printf '%s[ok]%s   %s\n' "$CASE_C_GREEN" "$CASE_C_RESET" "$*" >&2
}

diag_warn() {
  printf '%s[warn]%s %s\n' "$CASE_C_YELLOW" "$CASE_C_RESET" "$*" >&2
}

diag_fail() {
  printf '%s[fail]%s %s\n' "$CASE_C_RED" "$CASE_C_RESET" "$*" >&2
  diagnostics_failures=$((diagnostics_failures + 1))
}

diagnose() {
  diagnostics_failures=0
  ui_header "Case CLI diagnostics" "$CASE_NAME $CASE_VERSION"
  printf '%sRuntime%s\n' "$CASE_C_BOLD" "$CASE_C_RESET" >&2
  printf '  bash: %s\n' "$BASH_VERSION" >&2
  printf '  root: %s\n' "$CASE_ROOT" >&2
  printf '  data: %s\n' "$CASE_DATA_DIR" >&2
  printf '  os:   %s\n' "$(uname -srm 2>/dev/null || echo unknown)" >&2
  if ((BASH_VERSINFO[0] >= 4)); then diag_ok "Bash version is supported"; else diag_fail "Bash 4+ is required"; fi

  printf '\n%sDependencies%s\n' "$CASE_C_BOLD" "$CASE_C_RESET" >&2
  local tool
  for tool in curl jq; do
    if have "$tool"; then diag_ok "Required command available: $tool"; else diag_fail "Missing required command: $tool"; fi
  done
  for tool in flock timeout stat; do
    if have "$tool"; then diag_ok "Utility available: $tool"; else diag_warn "Optional utility missing: $tool"; fi
  done
  for tool in gum fzf secret-tool shellcheck; do
    if have "$tool"; then diag_ok "Optional command available: $tool"; else diag_warn "Optional command missing: $tool"; fi
  done

  printf '\n%sHarnesses%s\n' "$CASE_C_BOLD" "$CASE_C_RESET" >&2
  local h bin
  for h in $(registry_harness_ids); do
    bin="$(harness_binary "$h")"
    if harness_installed "$h"; then
      diag_ok "$(registry_harness_name "$h") installed: $bin ($(harness_version "$h"))"
    else
      diag_warn "$(registry_harness_name "$h") not installed: $bin"
    fi
  done

  printf '\n%sProviders%s\n' "$CASE_C_BOLD" "$CASE_C_RESET" >&2
  local p style base key_state models selected
  for p in $(registry_provider_ids); do
    if ! state_provider_exists "$p"; then
      printf '  %-22s not configured\n' "$p" >&2
      continue
    fi
    style="$(provider_style "$p")"
    base="$(provider_base_url "$p" "$style" 2>/dev/null)"
    key_state="$(secret_backend_for "$p")"
    models="$(state_provider_get_models "$p" | jq 'length' 2>/dev/null || echo 0)"
    selected="$(state_provider_get_selected "$p" | jq 'length' 2>/dev/null || echo 0)"
    printf '  %-22s style=%-9s key=%-8s models=%-4s selected=%-4s %s\n' "$p" "$style" "$key_state" "$models" "$selected" "$base" >&2
  done

  printf '\n%sFilesystem security%s\n' "$CASE_C_BOLD" "$CASE_C_RESET" >&2
  if path_permissions_secure "$CASE_STATE_FILE"; then diag_ok "State file permissions are restrictive"; else diag_fail "State file permissions are not restrictive"; fi
  if [[ -d "$CASE_SECRETS_DIR" ]]; then
    if path_permissions_secure "$CASE_SECRETS_DIR"; then diag_ok "Secrets directory permissions are restrictive"; else diag_fail "Secrets directory permissions are not restrictive"; fi
  fi
  local f
  for f in "$CASE_SECRETS_DIR"/*.key; do
    [[ -e "$f" ]] || continue
    if path_permissions_secure "$f"; then diag_ok "Credential file permissions are restrictive: $(basename "$f")"; else diag_fail "Credential file is readable by others: $f"; fi
  done

  printf '\n%sGenerated configurations%s\n' "$CASE_C_BOLD" "$CASE_C_RESET" >&2
  local gdir
  for h in $(registry_harness_ids); do
    gdir="$(harness_generated_dir "$h")"
    if [[ -d "$gdir" ]]; then
      local bad=0 jf
      for jf in "$gdir"/*.json; do
        [[ -e "$jf" ]] || continue
        json_valid "$jf" || { diag_fail "Invalid generated JSON: $jf"; bad=1; }
      done
      ((bad == 0)) && diag_ok "Generated files for '$h' are readable and valid where applicable"
    else
      printf '  %-12s no generated configuration\n' "$h" >&2
    fi
  done

  printf '\n%sNetwork reachability%s\n' "$CASE_C_BOLD" "$CASE_C_RESET" >&2
  for p in $(registry_provider_ids); do
    state_provider_exists "$p" || continue
    local url code
    style="$(provider_style "$p")"
    url="$(provider_models_url "$p" "$style" 2>/dev/null)" || continue
    [[ -n "$url" ]] || continue
    code="$("$CASE_CURL_BIN" -sS -o /dev/null -w '%{http_code}' --max-time 10 "$url" 2>/dev/null)" || code="000"
    case "$code" in
      200|401|403) diag_ok "Provider '$p' endpoint reachable (HTTP $code)" ;;
      000) diag_warn "Provider '$p' endpoint unreachable: $url" ;;
      404) diag_warn "Provider '$p' models endpoint returned 404: $url" ;;
      *) diag_warn "Provider '$p' endpoint returned HTTP $code: $url" ;;
    esac
  done

  printf '\n%sCompatibility summary%s\n' "$CASE_C_BOLD" "$CASE_C_RESET" >&2
  local supported=0 conditional=0 unsupported=0 status line
  for h in $(registry_harness_ids); do
    for p in $(registry_provider_ids); do
      line="$(compat_status "$h" "$p" 0)"
      status="$(cut -f1 <<<"$line")"
      case "$status" in
        supported) supported=$((supported + 1)) ;;
        conditional) conditional=$((conditional + 1)) ;;
        *) unsupported=$((unsupported + 1)) ;;
      esac
    done
  done
  printf '  supported=%d conditional=%d unsupported=%d\n' "$supported" "$conditional" "$unsupported" >&2

  printf '\n' >&2
  if ((diagnostics_failures > 0)); then
    log_error "Diagnostics completed with $diagnostics_failures failure(s)"
    return 1
  fi
  log_success "Diagnostics completed with no failures"
  return 0
}

security_check() {
  local failures=0
  ui_header "Security audit" "$CASE_NAME $CASE_VERSION"
  if path_permissions_secure "$CASE_STATE_FILE"; then
    diag_ok "State file is not group/world readable"
  else
    diag_fail "State file is group/world readable"
    failures=$((failures + 1))
  fi
  if path_permissions_secure "$CASE_SECRETS_DIR"; then
    diag_ok "Secrets directory is not group/world readable"
  else
    diag_fail "Secrets directory is group/world readable"
    failures=$((failures + 1))
  fi
  local f p key
  for f in "$CASE_SECRETS_DIR"/*.key; do
    [[ -e "$f" ]] || continue
    if path_permissions_secure "$f"; then
      diag_ok "Credential file is restrictive: $(basename "$f")"
    else
      diag_fail "Credential file is group/world readable: $f"
      failures=$((failures + 1))
    fi
  done
  for p in $(registry_provider_ids); do
    key="$(provider_key "$p" 2>/dev/null)" || key=""
    [[ -n "$key" ]] || continue
    if grep -Fq -- "$key" "$CASE_STATE_FILE" 2>/dev/null; then
      diag_fail "Credential for '$p' appears in the state file"
      failures=$((failures + 1))
    fi
    local gdir
    for f in "$CASE_GENERATED_DIR"/*/*; do
      [[ -f "$f" ]] || continue
      if grep -Fq -- "$key" "$f" 2>/dev/null; then
        diag_fail "Credential for '$p' appears in generated file: $f"
        failures=$((failures + 1))
      fi
    done
    if [[ -f "$CASE_LOG_FILE" ]] && grep -Fq -- "$key" "$CASE_LOG_FILE" 2>/dev/null; then
      diag_fail "Credential for '$p' appears in the log file"
      failures=$((failures + 1))
    fi
  done
  if [[ -f "$CASE_ROOT/.gitignore" ]] && grep -q '^data/' "$CASE_ROOT/.gitignore" 2>/dev/null && grep -q '^logs/' "$CASE_ROOT/.gitignore" 2>/dev/null; then
    diag_ok ".gitignore excludes runtime data and logs"
  else
    diag_warn ".gitignore does not exclude all runtime data"
  fi
  if ((failures > 0)); then
    log_error "Security audit found $failures issue(s)"
    return 1
  fi
  log_success "Security audit passed"
  return 0
}

logs_tail() {
  local n="${1:-80}"
  if [[ ! -f "$CASE_LOG_FILE" ]]; then
    log_warn "No log file at $CASE_LOG_FILE"
    return 1
  fi
  tail -n "$n" "$CASE_LOG_FILE"
}

status_show() {
  ui_header "Case CLI status" "$CASE_NAME $CASE_VERSION"
  printf '%sHarness profiles%s\n' "$CASE_C_BOLD" "$CASE_C_RESET" >&2
  local h provider model small installed
  for h in $(registry_harness_ids); do
    provider="$(models_active_provider "$h")"
    model="$(models_active_model "$h")"
    small="$(models_active_small "$h")"
    if harness_installed "$h"; then installed="installed"; else installed="missing"; fi
    if [[ -n "$provider" && -n "$model" ]]; then
      printf '  %-10s %-10s %-22s %s%s\n' "$h" "$installed" "$provider" "$model" "${small:+ (small: $small)}" >&2
    else
      printf '  %-10s %-10s %snot configured%s\n' "$h" "$installed" "$CASE_C_DIM" "$CASE_C_RESET" >&2
    fi
  done
  printf '\n%sProviders%s\n' "$CASE_C_BOLD" "$CASE_C_RESET" >&2
  local p key_state selected models style
  for p in $(registry_provider_ids); do
    if state_provider_exists "$p"; then
      style="$(provider_style "$p")"
      if provider_has_key "$p"; then key_state="$(secret_backend_for "$p")"; else key_state="no-key"; fi
      models="$(state_provider_get_models "$p" | jq 'length' 2>/dev/null || echo 0)"
      selected="$(state_provider_get_selected "$p" | jq 'length' 2>/dev/null || echo 0)"
      printf '  %-22s style=%-9s key=%-8s models=%-4s selected=%-4s\n' "$p" "$style" "$key_state" "$models" "$selected" >&2
    fi
  done
  printf '\n' >&2
}
