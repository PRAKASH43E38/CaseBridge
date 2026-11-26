#!/usr/bin/env bash

compat_probe() {
  local harness="$1"
  local provider="$2"
  local style="$3"
  local base url code
  case "$harness" in
    claude)
      base="$(provider_claude_base_url "$provider")"
      [[ -n "$base" ]] || { printf 'unknown'; return 0; }
      url="$(url_join "$base" "/v1/messages")"
      code="$(provider_probe_response_code "$url" anthropic "probe-model")"
      ;;
    codex)
      base="$(provider_responses_base_url "$provider")"
      [[ -n "$base" ]] || { printf 'unknown'; return 0; }
      url="$(url_join "$base" "/responses")"
      code="$(provider_probe_response_code "$url" openai "probe-model")"
      ;;
    opencode)
      case "$style" in
        anthropic)
          base="$(provider_claude_base_url "$provider")"
          url="$(url_join "$base" "/v1/messages")"
          code="$(provider_probe_response_code "$url" anthropic "probe-model")"
          ;;
        google)
          url="$(provider_models_url "$provider" google)"
          code="$("$CASE_CURL_BIN" -sS -o /dev/null -w '%{http_code}' --max-time 12 "$url" 2>/dev/null)" || code="000"
          ;;
        *)
          base="$(provider_base_url "$provider" openai)"
          url="$(url_join "$base" "/chat/completions")"
          code="$(provider_probe_response_code "$url" openai "probe-model")"
          ;;
      esac
      ;;
    gemini)
      url="$(provider_models_url "$provider" google)"
      code="$("$CASE_CURL_BIN" -sS -o /dev/null -w '%{http_code}' --max-time 12 "$url" 2>/dev/null)" || code="000"
      ;;
    *)
      printf 'unknown'
      return 0
      ;;
  esac
  case "$code" in
    200|400|401|403|405|422|429) printf 'supported' ;;
    404) printf 'unsupported' ;;
    *) printf 'unknown' ;;
  esac
}

compat_status() {
  local harness="$1"
  local provider="$2"
  local probe="${3:-0}"
  if ! registry_harness_exists "$harness"; then
    printf 'unsupported\tUnknown harness: %s\t\n' "$harness"
    return 0
  fi
  if ! registry_provider_exists "$provider"; then
    printf 'unsupported\tUnknown provider: %s\t\n' "$provider"
    return 0
  fi
  local style override override_status override_reason status reason cap formats pstyles
  style="$(provider_style_for_harness "$provider" "$harness" 2>/dev/null || true)"
  override="$(registry_compat_override "$harness" "$provider")"
  override_status=""
  override_reason=""
  if [[ -n "$override" && "$override" != "null" ]]; then
    override_status="$(jq -r '.status // empty' <<<"$override")"
    override_reason="$(jq -r '.reason // empty' <<<"$override")"
  fi
  if [[ -z "$style" ]]; then
    formats="$(registry_harness_json_field "$harness" formats | jq -r 'join(", ")' 2>/dev/null)"
    pstyles="$(provider_styles "$provider" | jq -r 'join(", ")' 2>/dev/null)"
    status="unsupported"
    reason="${override_reason:-No compatible API style (harness: ${formats:-none}; provider: ${pstyles:-none})}"
    printf '%s\t%s\t%s\n' "$status" "$reason" ""
    return 0
  fi
  if [[ -n "$override_status" ]]; then
    status="$override_status"
    reason="${override_reason:-Compatibility override}"
    if [[ "$probe" == "1" && "$status" != "unsupported" ]]; then
      local pr
      pr="$(compat_probe "$harness" "$provider" "$style")"
      case "$pr" in
        unsupported) status="unsupported"; reason="Endpoint probe returned 404 ($reason)" ;;
        unknown) [[ "$status" == "supported" ]] && status="conditional"; reason="Endpoint probe was inconclusive ($reason)" ;;
      esac
    fi
    printf '%s\t%s\t%s\n' "$status" "$reason" "$style"
    return 0
  fi
  if registry_harness_requires_responses "$harness"; then
    cap="$(provider_responses_capability "$provider")"
    case "$cap" in
      true) status="supported"; reason="Provider exposes the OpenAI Responses API" ;;
      partial) status="conditional"; reason="Provider Responses API support is model-specific; probe before launch" ;;
      false) status="unsupported"; reason="Harness requires the OpenAI Responses API, which this provider does not expose" ;;
      *) status="conditional"; reason="Provider Responses API support is unverified" ;;
    esac
  else
    status="supported"
    reason="API style '$style' is supported by $harness"
  fi
  if registry_provider_custom "$provider" && [[ "$status" == "supported" ]]; then
    status="conditional"
    reason="Custom endpoint; endpoint and model capabilities are unverified"
  fi
  if [[ "$probe" == "1" && "$status" != "unsupported" ]]; then
    local pr
    pr="$(compat_probe "$harness" "$provider" "$style")"
    case "$pr" in
      unsupported) status="unsupported"; reason="Endpoint probe returned 404 ($reason)" ;;
      unknown) [[ "$status" == "supported" ]] && status="conditional"; reason="Endpoint probe was inconclusive ($reason)" ;;
    esac
  fi
  printf '%s\t%s\t%s\n' "$status" "$reason" "$style"
}

compat_validate() {
  local harness="$1"
  local provider="$2"
  local probe="${3:-0}"
  local line status reason style
  line="$(compat_status "$harness" "$provider" "$probe")"
  status="$(cut -f1 <<<"$line")"
  reason="$(cut -f2 <<<"$line")"
  style="$(cut -f3 <<<"$line")"
  case "$status" in
    supported)
      log_success "Compatibility: supported ($harness / $provider / $style)"
      return 0
      ;;
    conditional)
      log_warn "Compatibility: conditional ($harness / $provider / $style): $reason"
      case_confirm "Continue with this conditional combination?" "n"
      return
      ;;
    untested)
      log_warn "Compatibility: untested ($harness / $provider / $style): $reason"
      case_confirm "Continue without verification?" "n"
      return
      ;;
    *)
      log_error "Compatibility: unsupported ($harness / $provider): $reason"
      return 1
      ;;
  esac
}

compat_matrix() {
  local filter_harness="${1:-}"
  local filter_provider="${2:-}"
  local probe="${3:-0}"
  local h p line status reason
  printf '%-10s %-22s %-12s %s\n' "HARNESS" "PROVIDER" "STATUS" "REASON" >&2
  printf '%-10s %-22s %-12s %s\n' "----------" "----------------------" "------------" "------" >&2
  for h in $(registry_harness_ids); do
    [[ -n "$filter_harness" && "$h" != "$filter_harness" ]] && continue
    for p in $(registry_provider_ids); do
      [[ -n "$filter_provider" && "$p" != "$filter_provider" ]] && continue
      line="$(compat_status "$h" "$p" "$probe")"
      status="$(cut -f1 <<<"$line")"
      reason="$(cut -f2 <<<"$line")"
      local color="$CASE_C_RESET"
      case "$status" in
        supported) color="$CASE_C_GREEN" ;;
        conditional) color="$CASE_C_YELLOW" ;;
        unsupported) color="$CASE_C_DIM" ;;
        *) color="$CASE_C_MAGENTA" ;;
      esac
      printf '%-10s %-22s %s%-12s%s %s\n' "$h" "$p" "$color" "$status" "$CASE_C_RESET" "$reason" >&2
    done
  done
}

compat_explain() {
  local harness="$1"
  local provider="$2"
  local line status reason style
  line="$(compat_status "$harness" "$provider" 0)"
  status="$(cut -f1 <<<"$line")"
  reason="$(cut -f2 <<<"$line")"
  style="$(cut -f3 <<<"$line")"
  printf 'Harness:  %s\n' "$(registry_harness_name "$harness")" >&2
  printf 'Provider: %s\n' "$(registry_provider_name "$provider")" >&2
  printf 'Style:    %s\n' "${style:-n/a}" >&2
  printf 'Status:   %s\n' "$status" >&2
  printf 'Reason:   %s\n' "$reason" >&2
  if [[ "$harness" == "claude" && "$status" == "unsupported" ]]; then
    local note
    note="$(registry_bridge_note)"
    [[ -n "$note" ]] && printf 'Bridge:   %s\n' "$note" >&2
  fi
}
