#!/usr/bin/env bash

adapter_claude_profile() {
  local harness="claude"
  local provider model small
  provider="$(models_active_provider "$harness")"
  model="$(models_active_model "$harness")"
  small="$(models_active_small "$harness")"
  [[ -n "$provider" && -n "$model" ]] || {
    log_error "Claude Code has no active provider/model profile"
    return 1
  }
  [[ -n "$small" ]] || small="$model"
  provider_has_style "$provider" anthropic || {
    log_error "Provider '$provider' does not expose an Anthropic-compatible API"
    return 1
  }
  printf '%s\x1f%s\x1f%s' "$provider" "$model" "$small"
}

adapter_claude_generate() {
  local profile provider model small
  profile="$(adapter_claude_profile)" || return 1
  IFS=$'\x1f' read -r provider model small <<<"$profile"
  local base auth_env dir env_file meta_file
  base="$(provider_claude_base_url "$provider")"
  [[ -n "$base" ]] || { log_error "No Claude-compatible base URL for '$provider'"; return 1; }
  auth_env="$(provider_claude_auth_env "$provider")"
  dir="$(harness_generated_dir claude)"
  mkdir -p "$dir" || return 1
  chmod 700 "$dir" 2>/dev/null || true
  env_file="$dir/claude.env"
  meta_file="$dir/claude.json"
  {
    printf 'export ANTHROPIC_BASE_URL=%s\n' "$(shell_quote "$base")"
    printf 'export ANTHROPIC_MODEL=%s\n' "$(shell_quote "$model")"
    printf 'export ANTHROPIC_SMALL_FAST_MODEL=%s\n' "$(shell_quote "$small")"
    printf 'export ANTHROPIC_DEFAULT_OPUS_MODEL=%s\n' "$(shell_quote "$model")"
    printf 'export ANTHROPIC_DEFAULT_SONNET_MODEL=%s\n' "$(shell_quote "$model")"
    printf 'export ANTHROPIC_DEFAULT_HAIKU_MODEL=%s\n' "$(shell_quote "$small")"
    printf 'export API_TIMEOUT_MS=%s\n' "$(shell_quote "3000000")"
    printf 'export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=%s\n' "$(shell_quote "1")"
  } | atomic_write "$env_file" 600 || return 1
  jq -n \
    --arg harness "claude" \
    --arg provider "$provider" \
    --arg model "$model" \
    --arg small "$small" \
    --arg base_url "$base" \
    --arg auth_env "$auth_env" \
    --arg generated_at "$(case_now)" \
    '{harness:$harness,provider:$provider,model:$model,small_model:$small,base_url:$base_url,auth_env:$auth_env,generated_at:$generated_at}' \
    | atomic_write "$meta_file" 600 || return 1
  printf '%s' "$env_file"
}

adapter_claude_launch() {
  local args=("$@")
  harness_require claude || return 1
  local profile provider model small
  profile="$(adapter_claude_profile)" || return 1
  IFS=$'\x1f' read -r provider model small <<<"$profile"
  adapter_claude_generate >/dev/null || return 1
  local key auth_env base
  key="$(provider_key "$provider" 2>/dev/null)" || key=""
  auth_env="$(provider_claude_auth_env "$provider")"
  base="$(provider_claude_base_url "$provider")"
  if [[ -z "$key" ]]; then
    log_warn "No credential stored for '$provider'; launching without an injected API key"
  fi
  if [[ "$CASE_DRY_RUN" == "1" ]]; then
    printf 'DRY RUN: claude %s\n' "${args[*]}" >&2
    printf 'DRY RUN: ANTHROPIC_BASE_URL=%s ANTHROPIC_MODEL=%s ANTHROPIC_SMALL_FAST_MODEL=%s %s=%s\n' \
      "$base" "$model" "$small" "$auth_env" "$(redact_secret "$key")" >&2
    return 0
  fi
  log_info "Launching Claude Code with $provider/$model"
  (
    unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL ANTHROPIC_MODEL ANTHROPIC_SMALL_FAST_MODEL
    unset ANTHROPIC_DEFAULT_OPUS_MODEL ANTHROPIC_DEFAULT_SONNET_MODEL ANTHROPIC_DEFAULT_HAIKU_MODEL
    export ANTHROPIC_BASE_URL="$base"
    export ANTHROPIC_MODEL="$model"
    export ANTHROPIC_SMALL_FAST_MODEL="$small"
    export ANTHROPIC_DEFAULT_OPUS_MODEL="$model"
    export ANTHROPIC_DEFAULT_SONNET_MODEL="$model"
    export ANTHROPIC_DEFAULT_HAIKU_MODEL="$small"
    export API_TIMEOUT_MS="3000000"
    export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1"
    if [[ -n "$key" ]]; then
      export "$auth_env=$key"
    fi
    exec claude "${args[@]}"
  )
}
