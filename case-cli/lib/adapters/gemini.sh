#!/usr/bin/env bash

adapter_gemini_profile() {
  local harness="gemini"
  local provider model style
  provider="$(models_active_provider "$harness")"
  model="$(models_active_model "$harness")"
  [[ -n "$provider" && -n "$model" ]] || {
    log_error "Gemini CLI has no active provider/model profile"
    return 1
  }
  style="$(provider_style_for_harness "$provider" "$harness")" || {
    log_error "Provider '$provider' is not Gemini-compatible"
    return 1
  }
  printf '%s\x1f%s\x1f%s' "$provider" "$model" "$style"
}

adapter_gemini_public_base() {
  local provider="$1"
  if [[ "$provider" == "gemini" ]]; then
    printf ''
    return 0
  fi
  local base
  base="$(provider_base_url "$provider" google)"
  base="${base%/}"
  base="${base%/v1beta}"
  base="${base%/v1}"
  printf '%s' "$base"
}

adapter_gemini_overlay() {
  local model="$1"
  local dir overlay source_home
  dir="$(harness_generated_dir gemini)"
  overlay="$dir/home"
  mkdir -p "$overlay" || return 1
  chmod 700 "$dir" "$overlay" 2>/dev/null || true
  source_home="${CASE_GEMINI_SOURCE_HOME:-$HOME/.gemini}"
  local user_settings="{}"
  if [[ -f "$source_home/settings.json" ]] && json_valid "$source_home/settings.json"; then
    user_settings="$(cat "$source_home/settings.json")"
  fi
  jq -n --argjson base "$user_settings" --arg model "$model" '
    $base
    | .security = (.security // {})
    | .security.auth = (.security.auth // {})
    | .security.auth.selectedType = "gemini-api-key"
    | .model = (.model // {})
    | .model.name = $model
  ' | atomic_write "$overlay/settings.json" 600 || return 1
  local entry
  for entry in extensions history logs trustedFolders.json projects.json installation_id; do
    if [[ -e "$source_home/$entry" && ! -e "$overlay/$entry" && ! -L "$overlay/$entry" ]]; then
      ln -s "$source_home/$entry" "$overlay/$entry" 2>/dev/null || true
    fi
  done
  printf '%s' "$overlay"
}

adapter_gemini_generate() {
  local profile provider model style
  profile="$(adapter_gemini_profile)" || return 1
  IFS=$'\x1f' read -r provider model style <<<"$profile"
  local overlay base dir env_file meta_file
  overlay="$(adapter_gemini_overlay "$model")" || return 1
  base="$(adapter_gemini_public_base "$provider")"
  dir="$(harness_generated_dir gemini)"
  env_file="$dir/gemini.env"
  meta_file="$dir/gemini.json"
  {
    printf 'export GEMINI_MODEL=%s\n' "$(shell_quote "$model")"
    printf 'export GEMINI_CLI_HOME=%s\n' "$(shell_quote "$overlay")"
    if [[ -n "$base" ]]; then
      printf 'export GOOGLE_GEMINI_BASE_URL=%s\n' "$(shell_quote "$base")"
    fi
  } | atomic_write "$env_file" 600 || return 1
  jq -n \
    --arg harness "gemini" \
    --arg provider "$provider" \
    --arg model "$model" \
    --arg base_url "$base" \
    --arg overlay "$overlay" \
    --arg generated_at "$(case_now)" \
    '{harness:$harness,provider:$provider,model:$model,base_url:$base_url,gemini_cli_home:$overlay,generated_at:$generated_at}' \
    | atomic_write "$meta_file" 600 || return 1
  printf '%s' "$overlay"
}

adapter_gemini_launch() {
  local args=("$@")
  harness_require gemini || return 1
  local profile provider model style
  profile="$(adapter_gemini_profile)" || return 1
  IFS=$'\x1f' read -r provider model style <<<"$profile"
  local overlay base key
  overlay="$(adapter_gemini_generate)" || return 1
  base="$(adapter_gemini_public_base "$provider")"
  key="$(provider_key "$provider" 2>/dev/null)" || key=""
  if [[ -z "$key" ]]; then
    log_warn "No credential stored for '$provider'; launching without an injected API key"
  fi
  if [[ "$CASE_DRY_RUN" == "1" ]]; then
    printf 'DRY RUN: GEMINI_CLI_HOME=%s GEMINI_MODEL=%s GOOGLE_GEMINI_BASE_URL=%s GEMINI_API_KEY=%s gemini --model %s %s\n' \
      "$overlay" "$model" "${base:-default}" "$(redact_secret "$key")" "$model" "${args[*]}" >&2
    return 0
  fi
  log_info "Launching Gemini CLI with $provider/$model"
  (
    unset GOOGLE_API_KEY GOOGLE_GENAI_USE_VERTEXAI GEMINI_CLI_AUTH_OVERRIDE
    export GEMINI_CLI_HOME="$overlay"
    export GEMINI_MODEL="$model"
    if [[ -n "$base" ]]; then
      export GOOGLE_GEMINI_BASE_URL="$base"
    fi
    if [[ -n "$key" ]]; then
      export GEMINI_API_KEY="$key"
    fi
    exec gemini --model "$model" "${args[@]}"
  )
}
