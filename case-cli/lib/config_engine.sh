#!/usr/bin/env bash

config_generate() {
  local harness="$1"
  registry_harness_exists "$harness" || { log_error "Unknown harness: $harness"; return 1; }
  local provider model small
  provider="$(models_active_provider "$harness")"
  model="$(models_active_model "$harness")"
  small="$(models_active_small "$harness")"
  if [[ -z "$provider" || -z "$model" ]]; then
    log_error "Harness '$harness' has no active provider/model profile. Run: case.sh configure $harness"
    return 1
  fi
  if ! provider_configured "$provider"; then
    log_error "Provider '$provider' is not configured"
    return 1
  fi
  local dir
  dir="$(harness_generated_dir "$harness")"
  mkdir -p "$dir" || return 1
  chmod 700 "$dir" 2>/dev/null || true
  local result
  result="$(harness_generate "$harness")" || return 1
  printf '%s' "$result"
}

config_show() {
  local harness="$1"
  local dir
  dir="$(harness_generated_dir "$harness")"
  if [[ ! -d "$dir" ]]; then
    log_error "No generated configuration for '$harness'"
    return 1
  fi
  local f
  for f in "$dir"/*; do
    [[ -f "$f" ]] || continue
    printf '%s==> %s <==%s\n' "$CASE_C_BOLD" "$f" "$CASE_C_RESET" >&2
    sed -n '1,200p' "$f" >&2
    printf '\n' >&2
  done
}

config_clean() {
  local harness="$1"
  local dir
  dir="$(harness_generated_dir "$harness")"
  [[ -d "$dir" ]] || { log_info "Nothing to clean for '$harness'"; return 0; }
  if ! case_confirm "Remove generated configuration for '$harness' at $dir?" "n"; then
    return 1
  fi
  rm -rf "$dir"
  log_success "Removed generated configuration for '$harness'"
}

config_validate() {
  local harness="$1"
  local dir f rc=0
  dir="$(harness_generated_dir "$harness")"
  [[ -d "$dir" ]] || { log_error "No generated configuration for '$harness'"; return 1; }
  for f in "$dir"/*.json; do
    [[ -e "$f" ]] || continue
    if json_valid "$f"; then
      log_success "Valid JSON: $f"
    else
      log_error "Invalid JSON: $f"
      rc=1
    fi
  done
  if [[ -f "$dir/claude.env" ]]; then
    if bash -n "$dir/claude.env" 2>/dev/null; then
      log_success "Valid shell env file: $dir/claude.env"
    else
      log_error "Invalid shell env file: $dir/claude.env"
      rc=1
    fi
  fi
  if [[ "$harness" == "opencode" && -f "$dir/opencode.json" ]]; then
    if harness_installed opencode; then
      local oc_out
      oc_out="$(CASE_OPENCODE_API_KEY="case-validation-placeholder" OPENCODE_CONFIG="$dir/opencode.json" timeout 30 opencode --pure debug config 2>/dev/null || true)"
      if [[ -n "$oc_out" ]] && jq -e . <<<"$oc_out" >/dev/null 2>&1; then
        log_success "OpenCode accepted the generated configuration"
      else
        log_warn "OpenCode config validation was inconclusive"
      fi
    fi
  fi
  if [[ "$harness" == "codex" && -f "$dir/codex.toml" ]]; then
    if harness_installed codex; then
      local out meta provider_id model base table
      meta="$dir/codex.json"
      provider_id="case_validation"
      model="case-validation"
      base="https://example.invalid/v1"
      if [[ -f "$meta" ]]; then
        provider_id="$(jq -r '.provider_id // "case_validation"' "$meta" 2>/dev/null || printf '%s' "case_validation")"
        model="$(jq -r '.model // "case-validation"' "$meta" 2>/dev/null || printf '%s' "case-validation")"
        base="$(jq -r '.base_url // "https://example.invalid/v1"' "$meta" 2>/dev/null || printf '%s' "https://example.invalid/v1")"
      fi
      table="{name=\"Case Validation\",base_url=\"${base}\",env_key=\"CASE_CODEX_API_KEY\",wire_api=\"responses\"}"
      out="$(CASE_CODEX_API_KEY="case-validation-placeholder" timeout 30 codex -c "model=\"${model}\"" -c "model_provider=\"${provider_id}\"" -c "model_providers.${provider_id}=${table}" doctor --json 2>/dev/null || true)"
      if [[ -n "$out" ]] && jq -e '.checks["config.load"].status != "fail"' <<<"$out" >/dev/null 2>&1; then
        log_success "Codex config parser accepted the generated override format"
      else
        log_warn "Codex config parser check was inconclusive"
      fi
    fi
  fi
  if [[ "$harness" == "gemini" && -f "$dir/home/.gemini/settings.json" ]]; then
    if jq -e '.security.auth.selectedType == "gemini-api-key"' "$dir/home/.gemini/settings.json" >/dev/null 2>&1; then
      log_success "Gemini CLI settings overlay is valid"
    else
      log_error "Gemini CLI settings overlay is missing the API-key auth selection"
      rc=1
    fi
  fi
  return "$rc"
}

config_assert_no_secret() {
  local harness="$1"
  local dir f key
  dir="$(harness_generated_dir "$harness")"
  [[ -d "$dir" ]] || return 0
  key=""
  local provider
  provider="$(models_active_provider "$harness")"
  if [[ -n "$provider" ]]; then
    key="$(provider_key "$provider" 2>/dev/null)" || key=""
  fi
  if [[ -z "$key" ]]; then
    return 0
  fi
  for f in "$dir"/*; do
    [[ -f "$f" ]] || continue
    if grep -Fq -- "$key" "$f" 2>/dev/null; then
      log_error "Credential material leaked into generated file: $f"
      return 1
    fi
  done
  return 0
}
