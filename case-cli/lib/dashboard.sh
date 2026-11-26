#!/usr/bin/env bash

dashboard_configure() {
  ui_header "Configure a harness" "Select a harness, then a provider, credential, models, and launch profile"
  local ids_file h_line h provider p_line provider_id provider_status style
  ids_file="$(mktemp "${TMPDIR:-/tmp}/case-harnesses.XXXXXX")"
  local h name installed
  for h in $(registry_harness_ids); do
    name="$(registry_harness_name "$h")"
    if harness_installed "$h"; then installed="installed"; else installed="not installed"; fi
    printf '%s\t%s [%s]\n' "$h" "$name" "$installed" >>"$ids_file"
  done
  h_line="$(ui_select_file "Harness" "$ids_file")" || { rm -f "$ids_file"; return 1; }
  rm -f "$ids_file"
  h="${h_line%%$'\t'*}"
  if ! harness_installed "$h"; then
    log_warn "$(registry_harness_name "$h") is not installed; configuration can still be generated"
    case_confirm "Continue anyway?" "n" || return 1
  fi
  local providers_file
  providers_file="$(mktemp "${TMPDIR:-/tmp}/case-providers.XXXXXX")"
  harness_provider_choices "$h" 0 >"$providers_file"
  if [[ ! -s "$providers_file" ]]; then
    log_error "No providers are compatible with $h"
    rm -f "$providers_file"
    return 1
  fi
  p_line="$(ui_select_file "Provider for $h" "$providers_file")" || { rm -f "$providers_file"; return 1; }
  rm -f "$providers_file"
  provider_id="$(cut -f1 <<<"$p_line")"
  provider_status="$(cut -f3 <<<"$p_line")"
  if [[ "$provider_status" == "unsupported" ]]; then
    log_error "Provider '$provider_id' is not compatible with '$h'"
    return 1
  fi
  if [[ "$provider_status" == "conditional" ]]; then
    case_confirm "This combination is conditional. Continue?" "n" || return 1
  fi
  style="$(provider_style_for_harness "$provider_id" "$h" 2>/dev/null || true)"
  if ! provider_configured "$provider_id"; then
    provider_configure "$provider_id" "" "" "$style" || return 1
    provider_test "$provider_id" || log_warn "Connection test did not pass; you can fix the provider later"
    models_discover "$provider_id" >/dev/null || true
  else
    log_info "Provider '$provider_id' is already configured"
    if ! provider_has_key "$provider_id"; then
      if case_confirm "No credential is stored. Set one now?" "y"; then
        local key
        key="$(ui_password "API key for $provider_id")" || key=""
        [[ -n "$key" ]] && secret_set "$provider_id" "$key"
      fi
    fi
    local model_count
    model_count="$(state_provider_get_models "$provider_id" | jq 'length' 2>/dev/null || echo 0)"
    if [[ "$model_count" == "0" ]] || case_confirm "Refresh discovered models for $provider_id?" "n"; then
      models_discover "$provider_id" >/dev/null || true
    fi
  fi
  models_select "$provider_id" >/dev/null || true
  models_choose_active "$h" "$provider_id" || return 1
  if [[ "$h" == "opencode" ]]; then
    local tool_choice
    tool_choice="$(ui_select_file "Tool-calling support for selected models" <(printf 'unknown\nsupported\nunsupported\n'))" || tool_choice="unknown"
    case "$tool_choice" in
      supported) state_provider_set_field "$provider_id" tool_call "true" ;;
      unsupported) state_provider_set_field "$provider_id" tool_call "false" ;;
      *) state_provider_set_field "$provider_id" tool_call "unknown" ;;
    esac
  fi
  compat_validate "$h" "$provider_id" 0 || return 1
  local config
  config="$(config_generate "$h")" || return 1
  log_success "Generated configuration: $config"
  config_assert_no_secret "$h" || return 1
  if case_confirm "Launch $(registry_harness_name "$h") now?" "y"; then
    launch_harness "$h"
  fi
}

dashboard_launch() {
  ui_header "Launch a harness" "Select a configured harness"
  local ids_file h_line h
  ids_file="$(mktemp "${TMPDIR:-/tmp}/case-launch.XXXXXX")"
  for h in $(registry_harness_ids); do
    local provider model
    provider="$(models_active_provider "$h")"
    model="$(models_active_model "$h")"
    if [[ -n "$provider" && -n "$model" ]]; then
      printf '%s\t%s -> %s/%s\n' "$h" "$(registry_harness_name "$h")" "$provider" "$model" >>"$ids_file"
    fi
  done
  if [[ ! -s "$ids_file" ]]; then
    rm -f "$ids_file"
    log_warn "No harness has an active profile. Configure one first."
    return 1
  fi
  h_line="$(ui_select_file "Launch" "$ids_file")" || { rm -f "$ids_file"; return 1; }
  rm -f "$ids_file"
  h="${h_line%%$'\t'*}"
  launch_harness "$h"
}

dashboard_providers() {
  while true; do
    ui_header "Providers" "Manage endpoints, credentials, discovery, and selected models"
    provider_list
    local menu_file action
    menu_file="$(mktemp "${TMPDIR:-/tmp}/case-provider-menu.XXXXXX")"
    printf '%s\n' "configure" "test" "discover models" "select models" "add model manually" "remove" "back" >"$menu_file"
    action="$(ui_select_file "Provider action" "$menu_file")" || { rm -f "$menu_file"; return 0; }
    rm -f "$menu_file"
    case "$action" in
      configure)
        local pfile p
        pfile="$(mktemp "${TMPDIR:-/tmp}/case-pids.XXXXXX")"
        registry_provider_ids >"$pfile"
        p="$(ui_select_file "Provider to configure" "$pfile")" || { rm -f "$pfile"; continue; }
        rm -f "$pfile"
        provider_configure "$p" || true
        ;;
      test)
        local pfile p
        pfile="$(mktemp "${TMPDIR:-/tmp}/case-pids.XXXXXX")"
        registry_provider_ids >"$pfile"
        p="$(ui_select_file "Provider to test" "$pfile")" || { rm -f "$pfile"; continue; }
        rm -f "$pfile"
        provider_test "$p" || true
        ;;
      discover\ models)
        local pfile p
        pfile="$(mktemp "${TMPDIR:-/tmp}/case-pids.XXXXXX")"
        registry_provider_ids >"$pfile"
        p="$(ui_select_file "Provider to discover" "$pfile")" || { rm -f "$pfile"; continue; }
        rm -f "$pfile"
        models_discover "$p" >/dev/null || true
        ;;
      select\ models)
        local pfile p
        pfile="$(mktemp "${TMPDIR:-/tmp}/case-pids.XXXXXX")"
        registry_provider_ids >"$pfile"
        p="$(ui_select_file "Provider" "$pfile")" || { rm -f "$pfile"; continue; }
        rm -f "$pfile"
        models_select "$p" >/dev/null || true
        ;;
      add\ model\ manually)
        local pfile p mid
        pfile="$(mktemp "${TMPDIR:-/tmp}/case-pids.XXXXXX")"
        registry_provider_ids >"$pfile"
        p="$(ui_select_file "Provider" "$pfile")" || { rm -f "$pfile"; continue; }
        rm -f "$pfile"
        mid="$(ui_input "Model ID")" || continue
        models_add "$p" "$mid" >/dev/null || true
        ;;
      remove)
        local pfile p
        pfile="$(mktemp "${TMPDIR:-/tmp}/case-pids.XXXXXX")"
        registry_provider_ids >"$pfile"
        p="$(ui_select_file "Provider to remove" "$pfile")" || { rm -f "$pfile"; continue; }
        rm -f "$pfile"
        provider_remove "$p" || true
        ;;
      back) return 0 ;;
    esac
    ui_pause
  done
}

dashboard_compat() {
  ui_header "Compatibility matrix" "Static matrix; use 'case.sh compat --probe' for endpoint probes"
  compat_matrix "" "" 0
  ui_pause
}

dashboard_diagnostics() {
  diagnose || true
  ui_pause
}

dashboard_help() {
  ui_header "Help" "Case CLI $CASE_VERSION"
  cat >&2 <<'EOF'
Workflow:
  1. Configure a harness.
  2. Choose a compatible provider.
  3. Store the provider API key.
  4. Discover models or register one manually.
  5. Select models and a default model.
  6. Review compatibility and generate configuration.
  7. Launch the original harness.

Safety:
  - User harness configuration files are not overwritten.
  - Credentials are stored in the system keyring when available, otherwise in 0600 files.
  - Generated configuration never contains the credential.
  - Launching uses process-local environment variables and isolated overlays.

Commands:
  case.sh --help
  case.sh configure [harness] [provider]
  case.sh launch [harness]
  case.sh providers list
  case.sh models discover <provider>
  case.sh compat
  case.sh diagnose
EOF
  ui_pause
}

dashboard() {
  if [[ "$CASE_NONINTERACTIVE" == "1" || ! -t 0 ]]; then
    log_error "The dashboard requires an interactive terminal. Use a subcommand or 'case.sh --help'."
    return 1
  fi
  while true; do
    ui_clear
    ui_header "$CASE_NAME $CASE_VERSION" "AI coding harness and model provider control center"
    local h configured=0 provider model
    for h in $(registry_harness_ids); do
      provider="$(models_active_provider "$h")"
      model="$(models_active_model "$h")"
      if [[ -n "$provider" && -n "$model" ]]; then
        printf '  %s%-10s%s %s -> %s/%s\n' "$CASE_C_GREEN" "$h" "$CASE_C_RESET" "$(registry_harness_name "$h")" "$provider" "$model" >&2
        configured=$((configured + 1))
      else
        printf '  %s%-10s%s %s\n' "$CASE_C_DIM" "$h" "$CASE_C_RESET" "$(registry_harness_name "$h")" >&2
      fi
    done
    printf '\n  Configured profiles: %d\n\n' "$configured" >&2
    local menu_file action
    menu_file="$(mktemp "${TMPDIR:-/tmp}/case-menu.XXXXXX")"
    printf '%s\n' \
      "Configure a harness" \
      "Launch a harness" \
      "Manage providers" \
      "Show status" \
      "Compatibility matrix" \
      "Diagnostics" \
      "Help" \
      "Exit" >"$menu_file"
    action="$(ui_select_file "Main menu" "$menu_file")" || { rm -f "$menu_file"; continue; }
    rm -f "$menu_file"
    case "$action" in
      "Configure a harness") dashboard_configure ;;
      "Launch a harness") dashboard_launch ;;
      "Manage providers") dashboard_providers ;;
      "Show status") status_show; ui_pause ;;
      "Compatibility matrix") dashboard_compat ;;
      "Diagnostics") dashboard_diagnostics ;;
      "Help") dashboard_help ;;
      "Exit") return 0 ;;
    esac
  done
}
