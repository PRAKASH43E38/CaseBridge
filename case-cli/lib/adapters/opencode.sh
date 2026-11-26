#!/usr/bin/env bash

adapter_opencode_profile() {
  local harness="opencode"
  local provider model small style
  provider="$(models_active_provider "$harness")"
  model="$(models_active_model "$harness")"
  small="$(models_active_small "$harness")"
  [[ -n "$provider" && -n "$model" ]] || {
    log_error "OpenCode has no active provider/model profile"
    return 1
  }
  style="$(provider_style_for_harness "$provider" "$harness")" || {
    log_error "Provider '$provider' has no API style compatible with OpenCode"
    return 1
  }
  printf '%s\x1f%s\x1f%s\x1f%s' "$provider" "$model" "$small" "$style"
}

adapter_opencode_npm() {
  local style="$1"
  case "$style" in
    anthropic) printf '@ai-sdk/anthropic' ;;
    google) printf '@ai-sdk/google' ;;
    *) printf '@ai-sdk/openai-compatible' ;;
  esac
}

adapter_opencode_generate() {
  local profile provider model small style
  profile="$(adapter_opencode_profile)" || return 1
  IFS=$'\x1f' read -r provider model small style <<<"$profile"
  local base npm provider_id provider_name headers tool models_json
  base="$(provider_opencode_base_url "$provider" "$style")"
  [[ -n "$base" ]] || { log_error "No base URL for provider '$provider'"; return 1; }
  npm="$(adapter_opencode_npm "$style")"
  provider_id="case_$(sanitize_id "$provider")"
  provider_name="Case: $(registry_provider_name "$provider")"
  headers="$(provider_extra_headers_json "$provider")"
  tool="$(provider_state_field "$provider" tool_call)"
  [[ -n "$tool" ]] || tool="unknown"
  models_json="$(state_provider_get_selected "$provider")"
  if [[ "$(jq 'length' <<<"$models_json")" == "0" ]]; then
    models_json="$(jq -c -n --arg m "$model" '[$m]')"
  else
    models_json="$(jq -c --arg m "$model" 'if index($m) then . else . + [$m] end | unique' <<<"$models_json")"
  fi
  local dir out
  dir="$(harness_generated_dir opencode)"
  mkdir -p "$dir" || return 1
  chmod 700 "$dir" 2>/dev/null || true
  out="$dir/opencode.json"
  jq -n \
    --arg provider_id "$provider_id" \
    --arg provider_name "$provider_name" \
    --arg npm "$npm" \
    --arg base "$base" \
    --arg model "$model" \
    --arg small "$small" \
    --arg tool "$tool" \
    --argjson models "$models_json" \
    --argjson headers "$headers" \
    '
    {
      "$schema": "https://opencode.ai/config.json",
      model: ($provider_id + "/" + $model),
      provider: {
        ($provider_id): {
          npm: $npm,
          name: $provider_name,
          options: (
            {baseURL: $base, apiKey: "{env:CASE_OPENCODE_API_KEY}"}
            + (if ($headers | length) > 0 then {headers: $headers} else {} end)
          ),
          models: (
            $models
            | map({
                key: .,
                value: (
                  {name: .}
                  + (if $tool == "true" then {tool_call: true}
                     elif $tool == "false" then {tool_call: false}
                     else {} end)
                )
              })
            | from_entries
          )
        }
      }
    }
    + (if $small != "" then {small_model: ($provider_id + "/" + $small)} else {} end)
    ' | atomic_write "$out" 600 || return 1
  if ! json_valid "$out"; then
    log_error "Generated OpenCode configuration is invalid"
    return 1
  fi
  printf '%s' "$out"
}

adapter_opencode_launch() {
  local args=("$@")
  harness_require opencode || return 1
  local profile provider model small style
  profile="$(adapter_opencode_profile)" || return 1
  IFS=$'\x1f' read -r provider model small style <<<"$profile"
  local config
  config="$(adapter_opencode_generate)" || return 1
  local key provider_id
  key="$(provider_key "$provider" 2>/dev/null)" || key=""
  provider_id="case_$(sanitize_id "$provider")"
  if [[ -z "$key" ]]; then
    log_warn "No credential stored for '$provider'; launching without an injected API key"
  fi
  if [[ "$CASE_DRY_RUN" == "1" ]]; then
    printf 'DRY RUN: OPENCODE_CONFIG=%s CASE_OPENCODE_API_KEY=%s opencode --model %s/%s %s\n' \
      "$config" "$(redact_secret "$key")" "$provider_id" "$model" "${args[*]}" >&2
    return 0
  fi
  log_info "Launching OpenCode with $provider/$model"
  (
    export OPENCODE_CONFIG="$config"
    if [[ -n "$key" ]]; then
      export CASE_OPENCODE_API_KEY="$key"
    fi
    exec opencode --model "$provider_id/$model" "${args[@]}"
  )
}
