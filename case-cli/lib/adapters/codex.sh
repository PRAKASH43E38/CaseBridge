#!/usr/bin/env bash

adapter_codex_profile() {
  local harness="codex"
  local provider model style
  provider="$(models_active_provider "$harness")"
  model="$(models_active_model "$harness")"
  [[ -n "$provider" && -n "$model" ]] || {
    log_error "Codex CLI has no active provider/model profile"
    return 1
  }
  style="$(provider_style_for_harness "$provider" "$harness")" || {
    log_error "Provider '$provider' is not OpenAI-compatible"
    return 1
  }
  printf '%s\x1f%s\x1f%s' "$provider" "$model" "$style"
}

adapter_codex_headers_toml() {
  local headers_json="$1"
  jq -r '
    to_entries
    | map("\"" + (.key | gsub("\\\\"; "\\\\\\\\") | gsub("\""; "\\\"")) + "\" = \"" + (.value | tostring | gsub("\\\\"; "\\\\\\\\") | gsub("\""; "\\\"")) + "\"")
    | "{ " + join(", ") + " }"
  ' <<<"$headers_json" 2>/dev/null || printf '{}'
}

adapter_codex_catalog() {
  local provider="$1"
  local models_json="$2"
  local out="$3"
  local context=128000
  if [[ "$provider" == "zai" ]]; then
    context=1048576
  fi
  jq -n --argjson models "$models_json" --argjson ctx "$context" '
    {
      models: (
        $models | map({
          slug: .,
          display_name: .,
          description: "Configured by Case CLI",
          default_reasoning_level: "high",
          supported_reasoning_levels: [
            {effort: "low", description: "Light reasoning"},
            {effort: "high", description: "Deep reasoning"}
          ],
          shell_type: "shell_command",
          visibility: "list",
          supported_in_api: true,
          priority: 0,
          base_instructions: "",
          supports_reasoning_summaries: true,
          default_reasoning_summary: "none",
          support_verbosity: false,
          apply_patch_tool_type: "freeform",
          truncation_policy: {mode: "bytes", limit: 10000},
          context_window: $ctx,
          max_context_window: $ctx,
          effective_context_window_percent: 95,
          supports_parallel_tool_calls: true,
          experimental_supported_tools: [],
          input_modalities: ["text"]
        })
      )
    }
  ' | atomic_write "$out" 600
}

adapter_codex_generate() {
  local profile provider model style
  profile="$(adapter_codex_profile)" || return 1
  IFS=$'\x1f' read -r provider model style <<<"$profile"
  local base headers headers_toml dir toml_file meta_file catalog_file provider_id provider_name
  base="$(provider_responses_base_url "$provider")"
  [[ -n "$base" ]] || { log_error "No Responses API base URL for '$provider'"; return 1; }
  headers="$(provider_extra_headers_json "$provider")"
  headers_toml="$(adapter_codex_headers_toml "$headers")"
  provider_id="case_$(sanitize_id "$provider")"
  provider_name="Case: $(registry_provider_name "$provider")"
  dir="$(harness_generated_dir codex)"
  mkdir -p "$dir" || return 1
  chmod 700 "$dir" 2>/dev/null || true
  toml_file="$dir/codex.toml"
  meta_file="$dir/codex.json"
  catalog_file="$dir/codex-models.json"
  {
    printf 'model = "%s"\n' "$(toml_escape "$model")"
    printf 'model_provider = "%s"\n' "$(toml_escape "$provider_id")"
    if [[ "$provider" == "zai" ]]; then
      printf 'model_catalog_json = "%s"\n' "$(toml_escape "$catalog_file")"
    fi
    printf '\n[model_providers.%s]\n' "$provider_id"
    printf 'name = "%s"\n' "$(toml_escape "$provider_name")"
    printf 'base_url = "%s"\n' "$(toml_escape "$base")"
    if [[ "$provider" == "openrouter" ]]; then
      printf 'auth = { command = "sh", args = ["-c", "printf %%s \\"$CASE_CODEX_API_KEY\\""] }\n'
    else
      printf 'env_key = "CASE_CODEX_API_KEY"\n'
    fi
    printf 'wire_api = "responses"\n'
    if [[ "$headers_toml" != "{}" ]]; then
      printf 'http_headers = %s\n' "$headers_toml"
    fi
  } | atomic_write "$toml_file" 600 || return 1
  local models_json
  models_json="$(state_provider_get_selected "$provider")"
  if [[ "$(jq 'length' <<<"$models_json")" == "0" ]]; then
    models_json="$(jq -c -n --arg m "$model" '[$m]')"
  fi
  if [[ "$provider" == "zai" ]]; then
    adapter_codex_catalog "$provider" "$models_json" "$catalog_file" || return 1
  else
    rm -f "$catalog_file"
  fi
  jq -n \
    --arg provider "$provider" \
    --arg provider_id "$provider_id" \
    --arg model "$model" \
    --arg base_url "$base" \
    --arg catalog "$([[ "$provider" == "zai" ]] && printf '%s' "$catalog_file")" \
    --argjson headers "$headers" \
    --arg generated_at "$(case_now)" \
    '{provider:$provider,provider_id:$provider_id,model:$model,base_url:$base_url,model_catalog_json:$catalog,headers:$headers,generated_at:$generated_at}' \
    | atomic_write "$meta_file" 600 || return 1
  printf '%s' "$toml_file"
}

adapter_codex_launch() {
  local args=("$@")
  harness_require codex || return 1
  local profile provider model style
  profile="$(adapter_codex_profile)" || return 1
  IFS=$'\x1f' read -r provider model style <<<"$profile"
  adapter_codex_generate >/dev/null || return 1
  local base headers headers_toml provider_id provider_name catalog key
  base="$(provider_responses_base_url "$provider")"
  headers="$(provider_extra_headers_json "$provider")"
  headers_toml="$(adapter_codex_headers_toml "$headers")"
  provider_id="case_$(sanitize_id "$provider")"
  provider_name="Case: $(registry_provider_name "$provider")"
  catalog="$(harness_generated_dir codex)/codex-models.json"
  key="$(provider_key "$provider" 2>/dev/null)" || key=""
  if [[ -z "$key" ]]; then
    log_warn "No credential stored for '$provider'; launching without an injected API key"
  fi
  local table
  if [[ "$provider" == "openrouter" ]]; then
    table="{name=\"$(toml_escape "$provider_name")\",base_url=\"$(toml_escape "$base")\",wire_api=\"responses\",auth={command=\"sh\",args=[\"-c\",\"printf %s \\\"\$CASE_CODEX_API_KEY\\\"\"]}"
  else
    table="{name=\"$(toml_escape "$provider_name")\",base_url=\"$(toml_escape "$base")\",env_key=\"CASE_CODEX_API_KEY\",wire_api=\"responses\""
  fi
  if [[ "$headers_toml" != "{}" ]]; then
    table+=",http_headers=$headers_toml"
  fi
  table+="}"
  local -a overrides=(
    "-c" "model=\"$(toml_escape "$model")\""
    "-c" "model_provider=\"$(toml_escape "$provider_id")\""
    "-c" "model_providers.${provider_id}=${table}"
  )
  if [[ "$provider" == "zai" && -f "$catalog" ]]; then
    overrides+=("-c" "model_catalog_json=\"$(toml_escape "$catalog")\"")
  fi
  if [[ "$CASE_DRY_RUN" == "1" ]]; then
    printf 'DRY RUN: CASE_CODEX_API_KEY=%s codex %s %s\n' "$(redact_secret "$key")" "${overrides[*]}" "${args[*]}" >&2
    return 0
  fi
  log_info "Launching Codex CLI with $provider/$model"
  (
    if [[ -n "$key" ]]; then
      export CASE_CODEX_API_KEY="$key"
    fi
    exec codex "${overrides[@]}" "${args[@]}"
  )
}
