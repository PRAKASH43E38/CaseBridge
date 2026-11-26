#!/usr/bin/env bash

provider_state_field() {
  local id="$1"
  local field="$2"
  state_provider_field "$id" "$field"
}

provider_style() {
  local id="$1"
  local style
  style="$(provider_state_field "$id" style)"
  if [[ -n "$style" ]]; then
    printf '%s' "$style"
    return 0
  fi
  style="$(registry_provider_field "$id" styles | jq -r '.[0] // empty' 2>/dev/null)"
  printf '%s' "$style"
}

provider_styles() {
  local id="$1"
  registry_provider_json_field "$id" styles
}

provider_has_style() {
  local id="$1"
  local style="$2"
  local state_style
  state_style="$(provider_state_field "$id" style)"
  if [[ -n "$state_style" ]]; then
    [[ "$state_style" == "$style" ]]
    return
  fi
  registry_provider_has_style "$id" "$style"
}

provider_style_for_harness() {
  local id="$1"
  local harness="$2"
  local formats style
  formats="$(registry_harness_json_field "$harness" formats)"
  if [[ "$harness" == "opencode" ]]; then
    for style in openai anthropic google; do
      if provider_has_style "$id" "$style" && jq -e --arg s "$style" 'index($s) != null' <<<"$formats" >/dev/null 2>&1; then
        printf '%s' "$style"
        return 0
      fi
    done
    return 1
  fi
  if [[ "$harness" == "codex" ]]; then
    provider_has_style "$id" openai && { printf 'openai'; return 0; }
    return 1
  fi
  for style in anthropic openai google; do
    if provider_has_style "$id" "$style" && jq -e --arg s "$style" 'index($s) != null' <<<"$formats" >/dev/null 2>&1; then
      printf '%s' "$style"
      return 0
    fi
  done
  return 1
}

provider_base_url() {
  local id="$1"
  local style="${2:-$(provider_style "$id")}"
  local base
  base="$(provider_state_field "$id" base_url)"
  if [[ -n "$base" ]]; then
    if [[ "$style" == "anthropic" ]]; then
      local abase
      abase="$(provider_state_field "$id" anthropic_base_url)"
      [[ -n "$abase" ]] && { printf '%s' "$abase"; return 0; }
    fi
    printf '%s' "$base"
    return 0
  fi
  case "$style" in
    anthropic)
      base="$(registry_provider_field "$id" anthropic_base_url)"
      [[ -n "$base" ]] || base="$(registry_provider_field "$id" base_url)"
      ;;
    *)
      base="$(registry_provider_field "$id" base_url)"
      ;;
  esac
  printf '%s' "$base"
}

provider_responses_base_url() {
  local id="$1"
  local base
  base="$(provider_state_field "$id" responses_base_url)"
  if [[ -z "$base" ]]; then
    base="$(registry_provider_field "$id" responses_base_url)"
  fi
  if [[ -z "$base" ]]; then
    base="$(provider_base_url "$id" openai)"
  fi
  printf '%s' "$base"
}

provider_models_path() {
  local id="$1"
  local style="${2:-$(provider_style "$id")}"
  if [[ "$style" == "anthropic" ]]; then
    local p
    p="$(registry_provider_field "$id" anthropic_models_path)"
    [[ -n "$p" ]] && { printf '%s' "$p"; return 0; }
  fi
  registry_provider_field "$id" models_path
}

provider_models_url() {
  local id="$1"
  local style="${2:-$(provider_style "$id")}"
  local base path
  base="$(provider_base_url "$id" "$style")"
  path="$(provider_models_path "$id" "$style")"
  [[ -n "$base" ]] || return 1
  if [[ "$style" == "anthropic" && "$base" == */v1 && "$path" == /v1/* ]]; then
    path="${path#/v1}"
  fi
  url_join "$base" "$path"
}

provider_auth_type() {
  local id="$1"
  local t
  t="$(provider_state_field "$id" auth_type)"
  [[ -n "$t" ]] || t="$(registry_provider_field "$id" auth.type)"
  printf '%s' "$t"
}

provider_auth_env() {
  local id="$1"
  local e
  e="$(provider_state_field "$id" auth_env)"
  [[ -n "$e" ]] || e="$(registry_provider_field "$id" auth.env)"
  printf '%s' "$e"
}

provider_claude_auth_env() {
  local id="$1"
  local e
  e="$(provider_state_field "$id" claude_auth_env)"
  [[ -n "$e" ]] || e="$(registry_provider_field "$id" claude_auth_env)"
  [[ -n "$e" ]] || e="ANTHROPIC_AUTH_TOKEN"
  printf '%s' "$e"
}

provider_extra_headers_json() {
  local id="$1"
  local reg state
  reg="$(registry_provider_json_field "$id" extra_headers)"
  state="$(provider_state_field "$id" extra_headers)"
  [[ "$reg" == "null" || -z "$reg" ]] && reg='{}'
  [[ "$state" == "null" || -z "$state" ]] && state='{}'
  jq -c -n --argjson a "$reg" --argjson b "$state" '$a + $b' 2>/dev/null || printf '{}'
}

provider_key() {
  local id="$1"
  secret_get "$id" 2>/dev/null
}

provider_has_key() {
  local id="$1"
  secret_exists "$id"
}

provider_responses_capability() {
  local id="$1"
  local v
  v="$(provider_state_field "$id" responses)"
  [[ -n "$v" ]] || v="$(registry_provider_field "$id" responses)"
  [[ -n "$v" ]] || v="unknown"
  printf '%s' "$v"
}

provider_configured() {
  local id="$1"
  state_provider_exists "$id" || return 1
  local base
  base="$(provider_state_field "$id" base_url)"
  if registry_provider_custom "$id" && [[ -z "$base" ]]; then
    return 1
  fi
  return 0
}

provider_validate_url() {
  local url="$1"
  [[ "$url" =~ ^https?://[^[:space:]]+$ ]]
}

provider_validate_headers_json() {
  local json="$1"
  jq -e 'type == "object" and all(.[]; type == "string")' <<<"$json" >/dev/null 2>&1
}

provider_configure() {
  local id="$1"
  local key_input="${2:-}"
  local base_override="${3:-}"
  local style_override="${4:-}"
  local headers_override="${5:-}"
  local responses_override="${6:-}"

  registry_provider_exists "$id" || die "Unknown provider: $id" 2
  local name
  name="$(registry_provider_name "$id")"
  local style
  style="$style_override"
  if [[ -z "$style" ]]; then
    style="$(provider_style "$id")"
  fi
  if registry_provider_custom "$id"; then
    if [[ -z "$style_override" ]]; then
      local styles
      styles="$(provider_styles "$id" | jq -r '.[]' 2>/dev/null)"
      if [[ "$(wc -l <<<"$styles")" -gt 1 ]]; then
        local styles_file
        styles_file="$(mktemp)"
        printf '%s\n' "$styles" >"$styles_file"
        style="$(ui_select_file "API style for $name" "$styles_file")" || { rm -f "$styles_file"; return 1; }
        rm -f "$styles_file"
      else
        style="$(head -n1 <<<"$styles")"
      fi
    fi
  fi
  if [[ -z "$style" ]]; then
    die "No API style is available for provider '$id'" 2
  fi
  provider_has_style "$id" "$style" || die "Provider '$id' does not support style '$style'" 2

  local base=""
  if registry_provider_custom "$id"; then
    base="$base_override"
    if [[ -z "$base" ]]; then
      local existing
      existing="$(provider_state_field "$id" base_url)"
      base="$(ui_input "Base URL for $name ($style)" "$existing")" || return 1
    fi
    provider_validate_url "$base" || die "Invalid base URL: $base" 2
  elif [[ -n "$base_override" ]]; then
    provider_validate_url "$base_override" || die "Invalid base URL: $base_override" 2
    base="$base_override"
  else
    base="$(provider_state_field "$id" base_url)"
  fi

  local anthropic_base=""
  if [[ "$style" == "anthropic" ]]; then
    anthropic_base="$base"
    if [[ -z "$anthropic_base" ]]; then
      anthropic_base="$(provider_state_field "$id" anthropic_base_url)"
      if [[ -z "$anthropic_base" ]]; then
        anthropic_base="$(registry_provider_field "$id" anthropic_base_url)"
      fi
    fi
  fi

  local responses_base=""
  if [[ "$style" == "openai" ]]; then
    responses_base="$(provider_state_field "$id" responses_base_url)"
    if [[ -z "$responses_base" ]]; then
      responses_base="$(registry_provider_field "$id" responses_base_url)"
    fi
    if [[ -n "$responses_override" ]]; then
      provider_validate_url "$responses_override" || die "Invalid Responses base URL: $responses_override" 2
      responses_base="$responses_override"
    elif registry_provider_custom "$id" && [[ -z "$responses_base" ]]; then
      responses_base="$base"
    fi
  fi

  local headers_json
  headers_json="$(provider_extra_headers_json "$id")"
  if [[ -n "$headers_override" ]]; then
    provider_validate_headers_json "$headers_override" || die "Headers must be a JSON object of strings" 2
    headers_json="$headers_override"
  fi

  local key="$key_input"
  if [[ "${CASE_NO_KEY_PROMPT:-0}" == "1" ]]; then
    key=""
  elif [[ -z "$key" ]]; then
    if provider_has_key "$id"; then
      if ui_confirm "A credential is already stored for $name. Replace it?" "n"; then
        key="$(ui_password "API key for $name (empty to keep existing)")" || key=""
      fi
    else
      key="$(ui_password "API key for $name (empty for no authentication)")" || key=""
    fi
  fi
  if [[ -n "$key" ]]; then
    secret_set "$id" "$key" || return 1
  fi

  state_provider_ensure "$id" "$name"
  if registry_provider_custom "$id"; then
    state_provider_set_field "$id" style "$style"
  fi
  state_provider_set_field "$id" base_url "$base"
  if [[ -n "$anthropic_base" ]]; then
    state_provider_set_field "$id" anthropic_base_url "$anthropic_base"
  fi
  if [[ -n "$responses_base" ]]; then
    state_provider_set_field "$id" responses_base_url "$responses_base"
  fi
  state_provider_set_field_json "$id" extra_headers "$headers_json"
  state_provider_set_field "$id" auth_type "$(provider_auth_type "$id")"
  state_provider_set_field "$id" auth_env "$(provider_auth_env "$id")"
  state_provider_set_field "$id" configured_at "$(case_now)"
  if [[ -n "$responses_override" ]]; then
    state_provider_set_field "$id" responses "$responses_override"
  fi
  log_success "Provider '$name' configured"
}

http_curl_config_header() {
  local key="$1"
  local value="$2"
  local escaped
  escaped="${value//\\/\\\\}"
  escaped="${escaped//\"/\\\"}"
  printf 'header = "%s: %s"\n' "$key" "$escaped"
}

http_request_json() {
  local method="$1"
  local url="$2"
  local key="$3"
  local auth_type="$4"
  local headers_json="$5"
  local out_file="$6"
  local body_file="${7:-}"
  local timeout="${8:-$CASE_HTTP_TIMEOUT}"
  local cfg
  cfg="$(mktemp "${TMPDIR:-/tmp}/case-curl.XXXXXX")" || return 1
  chmod 600 "$cfg" 2>/dev/null || true
  {
    printf 'silent\n'
    printf 'show-error\n'
    printf 'location\n'
    printf 'max-time = %s\n' "$timeout"
    printf 'connect-timeout = 10\n'
    printf 'retry = 1\n'
    printf 'retry-delay = 1\n'
    printf 'url = "%s"\n' "${url//\"/\\\"}"
    printf 'request = "%s"\n' "$method"
  } >"$cfg"
  if [[ -n "$key" ]]; then
    case "$auth_type" in
      bearer) http_curl_config_header "Authorization" "Bearer $key" >>"$cfg" ;;
      x-api-key) http_curl_config_header "x-api-key" "$key" >>"$cfg" ;;
      x-goog-api-key) http_curl_config_header "x-goog-api-key" "$key" >>"$cfg" ;;
      header)
        local auth_header_name
        auth_header_name="$(provider_state_field "$id" auth_header)"
        [[ -n "$auth_header_name" ]] || auth_header_name="Authorization"
        http_curl_config_header "$auth_header_name" "$key" >>"$cfg"
        ;;
    esac
  fi
  if [[ -n "$headers_json" && "$headers_json" != "{}" ]]; then
    local hname hvalue
    while IFS=$'\t' read -r hname hvalue; do
      [[ -n "$hname" ]] && http_curl_config_header "$hname" "$hvalue" >>"$cfg"
    done < <(jq -r 'to_entries[] | [.key, (.value | tostring)] | @tsv' <<<"$headers_json" 2>/dev/null)
  fi
  if [[ -n "$body_file" ]]; then
    printf 'data-binary = "@%s"\n' "${body_file//\"/\\\"}" >>"$cfg"
  fi
  local code
  code="$("$CASE_CURL_BIN" --config "$cfg" -o "$out_file" -w '%{http_code}' 2>/dev/null)" || code="000"
  rm -f "$cfg"
  printf '%s' "$code"
}

provider_probe_response_code() {
  local url="$1"
  local style="$2"
  local model="$3"
  local body_file out_file code
  body_file="$(mktemp "${TMPDIR:-/tmp}/case-body.XXXXXX")"
  out_file="$(mktemp "${TMPDIR:-/tmp}/case-out.XXXXXX")"
  chmod 600 "$body_file" "$out_file" 2>/dev/null || true
  case "$style" in
    anthropic)
      printf '{"model":"%s","max_tokens":1,"messages":[{"role":"user","content":"hi"}]}' "$model" >"$body_file"
      ;;
    google)
      printf '{"contents":[{"role":"user","parts":[{"text":"hi"}]}],"generationConfig":{"maxOutputTokens":1}}' >"$body_file"
      ;;
    *)
      printf '{"model":"%s","input":"hi","max_output_tokens":1}' "$model" >"$body_file"
      ;;
  esac
  code="$(http_request_json POST "$url" "" "none" "{}" "$out_file" "$body_file" 12)"
  rm -f "$body_file" "$out_file"
  printf '%s' "$code"
}

provider_probe() {
  local id="$1"
  local style="${2:-$(provider_style "$id")}"
  local model
  model="$(state_provider_get_selected "$id" | jq -r '.[0] // empty' 2>/dev/null)"
  if [[ -z "$model" ]]; then
    model="$(registry_provider_static_models "$id" | jq -r '.[0] // empty' 2>/dev/null)"
  fi
  [[ -n "$model" ]] || model="probe-model"
  local base url code
  base="$(provider_base_url "$id" "$style")"
  [[ -n "$base" ]] || { printf 'unknown'; return 0; }
  case "$style" in
    anthropic) url="$(url_join "$base" "/v1/messages")" ;;
    google) url="$(provider_models_url "$id" "$style")" ;;
    *) url="$(url_join "$base" "/responses")" ;;
  esac
  if [[ "$style" == "google" ]]; then
    code="$("$CASE_CURL_BIN" -sS -o /dev/null -w '%{http_code}' --max-time 12 "$url" 2>/dev/null)" || code="000"
  else
    code="$(provider_probe_response_code "$url" "$style" "$model")"
  fi
  case "$code" in
    200|400|401|403|405|422|429) printf 'supported' ;;
    404) printf 'unsupported' ;;
    000) printf 'unknown' ;;
    *) printf 'unknown' ;;
  esac
}

provider_test() {
  local id="$1"
  registry_provider_exists "$id" || { log_error "Unknown provider: $id"; return 1; }
  provider_configured "$id" || { log_error "Provider '$id' is not configured"; return 1; }
  local style url key auth_type headers code out_file body_snippet
  style="$(provider_style "$id")"
  url="$(provider_models_url "$id" "$style")" || { log_error "No models URL for provider '$id'"; return 1; }
  key="$(provider_key "$id" 2>/dev/null)" || key=""
  auth_type="$(provider_auth_type "$id")"
  headers="$(provider_extra_headers_json "$id")"
  out_file="$(mktemp "${TMPDIR:-/tmp}/case-test.XXXXXX")"
  chmod 600 "$out_file" 2>/dev/null || true
  code="$(http_request_json GET "$url" "$key" "$auth_type" "$headers" "$out_file")"
  case "$code" in
    200)
      local count
      count="$(models_parse "$style" "$out_file" | wc -l | tr -d ' ')"
      log_success "Connection OK (HTTP 200, $count models listed)"
      rm -f "$out_file"
      return 0
      ;;
    401|403)
      log_error "Authentication failed (HTTP $code). Check the API key."
      ;;
    404)
      log_error "Models endpoint not found (HTTP 404): $url"
      ;;
    000)
      log_error "Network/TLS failure while contacting $url"
      ;;
    *)
      body_snippet="$(head -c 240 "$out_file" 2>/dev/null | tr '\n' ' ')"
      log_error "Connection test failed (HTTP $code)${body_snippet:+: $body_snippet}"
      ;;
  esac
  rm -f "$out_file"
  return 1
}

models_parse() {
  local style="$1"
  local file="$2"
  local jq_filter
  case "$style" in
    anthropic)
      jq_filter='(.data[]? | objects | (.id // .name)), (.models[]? | objects | (.id // .name))'
      ;;
    google)
      jq_filter='(.models[]? | objects | (.name // .id)), (.data[]? | objects | (.id // .name))'
      ;;
    *)
      jq_filter='(.data[]? | objects | (.id // .name)), (.models[]? | objects | (.id // .name))'
      ;;
  esac
  jq -r "($jq_filter) | select(. != null) | tostring" "$file" 2>/dev/null \
    | sed 's#^models/##' \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' \
    | grep -v '^$' \
    | sort -u
}

models_fetch() {
  local id="$1"
  local style url key auth_type headers out_file code
  style="$(provider_style "$id")"
  url="$(provider_models_url "$id" "$style")" || return 1
  key="$(provider_key "$id" 2>/dev/null)" || key=""
  auth_type="$(provider_auth_type "$id")"
  headers="$(provider_extra_headers_json "$id")"
  out_file="$(mktemp "${TMPDIR:-/tmp}/case-models.XXXXXX")"
  chmod 600 "$out_file" 2>/dev/null || true
  code="$(http_request_json GET "$url" "$key" "$auth_type" "$headers" "$out_file")"
  if [[ "$code" != "200" ]]; then
    log_warn "Model discovery failed for '$id' (HTTP $code) at $url"
    rm -f "$out_file"
    return 1
  fi
  models_parse "$style" "$out_file"
  local rc=$?
  rm -f "$out_file"
  return "$rc"
}

models_discover() {
  local id="$1"
  registry_provider_exists "$id" || { log_error "Unknown provider: $id"; return 1; }
  local discovered="" count=0
  if discovered="$(models_fetch "$id" 2>/dev/null)"; then
    count="$(grep -c . <<<"$discovered" || true)"
  fi
  if [[ -z "$discovered" || "$count" == "0" ]]; then
    local static
    static="$(registry_provider_static_models "$id" | jq -r '.[]?' 2>/dev/null)"
    if [[ -n "$static" ]]; then
      log_warn "Dynamic discovery unavailable; using the provider's static model fallback"
      discovered="$static"
      count="$(grep -c . <<<"$discovered" || true)"
    fi
  fi
  if [[ -z "$discovered" || "$count" == "0" ]]; then
    log_error "No models discovered. Use 'models add $id <model-id>' to register one manually."
    return 1
  fi
  local models_json
  models_json="$(printf '%s\n' "$discovered" | jq -R -s 'split("\n") | map(select(length > 0)) | unique')"
  state_provider_set_models "$id" "$models_json"
  state_provider_set_field "$id" last_discovery "$(case_now)"
  local selected
  selected="$(state_provider_get_selected "$id")"
  local filtered
  filtered="$(jq -c --argjson models "$models_json" '[.[] | select(. as $m | $models | index($m))]' <<<"$selected" 2>/dev/null || printf '[]')"
  state_provider_set_selected "$id" "$filtered"
  log_success "Discovered $count models for '$id'"
  printf '%s\n' "$discovered"
}

provider_remove() {
  local id="$1"
  registry_provider_exists "$id" || { log_error "Unknown provider: $id"; return 1; }
  if ! case_confirm "Remove provider '$id', its cached models, and its stored credential?" "n"; then
    log_info "Cancelled"
    return 1
  fi
  secret_delete "$id" 2>/dev/null || true
  state_mutate 'del(.providers[$id])' --arg id "$id"
  local harness_ids
  harness_ids="$(jq -r --arg id "$id" '.harnesses | to_entries[] | select(.value.provider == $id) | .key' "$CASE_STATE_FILE" 2>/dev/null || true)"
  local h
  for h in $harness_ids; do
    state_harness_clear "$h"
  done
  log_success "Provider '$id' removed"
}

provider_list() {
  local ids id name style base key_state models selected harnesses
  ids="$(registry_provider_ids)"
  printf '%-22s %-22s %-10s %-10s %-8s %-8s\n' "PROVIDER" "NAME" "STYLE" "KEY" "MODELS" "SELECTED" >&2
  printf '%-22s %-22s %-10s %-10s %-8s %-8s\n' "------------------------" "------------------------" "----------" "----------" "--------" "--------" >&2
  for id in $ids; do
    name="$(registry_provider_name "$id")"
    style="$(provider_style "$id")"
    base="$(provider_base_url "$id" "$style" 2>/dev/null)"
    if provider_has_key "$id"; then
      key_state="$(secret_backend_for "$id")"
    else
      key_state="none"
    fi
    if state_provider_exists "$id"; then
      models="$(state_provider_get_models "$id" | jq 'length' 2>/dev/null || echo 0)"
      selected="$(state_provider_get_selected "$id" | jq 'length' 2>/dev/null || echo 0)"
    else
      models="-"
      selected="-"
    fi
    printf '%-22s %-22s %-10s %-10s %-8s %-8s\n' "$id" "$name" "$style" "$key_state" "$models" "$selected" >&2
    if [[ -n "$base" ]]; then
      printf '  %s%s%s\n' "$CASE_C_DIM" "$base" "$CASE_C_RESET" >&2
    fi
  done
}

provider_require_ready() {
  local id="$1"
  local harness="$2"
  provider_configured "$id" || { log_error "Provider '$id' is not configured"; return 1; }
  local style
  style="$(provider_style_for_harness "$id" "$harness")" || {
    log_error "Provider '$id' has no API style compatible with harness '$harness'"
    return 1
  }
  local base
  base="$(provider_base_url "$id" "$style")"
  [[ -n "$base" ]] || { log_error "Provider '$id' has no base URL for style '$style'"; return 1; }
  if ! provider_has_key "$id"; then
    log_warn "Provider '$id' has no stored credential; the harness may fail if the endpoint requires one"
  fi
  return 0
}

provider_claude_base_url() {
  local id="$1"
  local base
  base="$(provider_base_url "$id" anthropic)"
  base="${base%/}"
  if [[ "$base" == */v1 ]]; then
    base="${base%/v1}"
  fi
  printf '%s' "$base"
}

provider_opencode_base_url() {
  local id="$1"
  local style="$2"
  local base
  base="$(provider_base_url "$id" "$style")"
  base="${base%/}"
  if [[ "$style" == "anthropic" ]]; then
    url_ensure_v1 "$base"
    return
  fi
  printf '%s' "$base"
}
