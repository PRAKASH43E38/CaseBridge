#!/usr/bin/env bash

CASE_PROVIDERS_FILE="${CASE_PROVIDERS_FILE:-$CASE_CONFIG_DIR/providers.json}"
CASE_HARNESSES_FILE="${CASE_HARNESSES_FILE:-$CASE_CONFIG_DIR/harnesses.json}"
CASE_COMPAT_FILE="${CASE_COMPAT_FILE:-$CASE_CONFIG_DIR/compatibility.json}"

registry_validate() {
  local file
  for file in "$CASE_PROVIDERS_FILE" "$CASE_HARNESSES_FILE" "$CASE_COMPAT_FILE"; do
    if [[ ! -f "$file" ]]; then
      log_error "Registry file missing: $file"
      return 1
    fi
    if ! json_valid "$file"; then
      log_error "Registry file is not valid JSON: $file"
      return 1
    fi
  done
  jq -e '.providers | type == "object"' "$CASE_PROVIDERS_FILE" >/dev/null || return 1
  jq -e '.harnesses | type == "object"' "$CASE_HARNESSES_FILE" >/dev/null || return 1
  return 0
}

registry_provider_ids() {
  jq -r '.providers | keys[]' "$CASE_PROVIDERS_FILE" | sort
}

registry_harness_ids() {
  jq -r '.harnesses | keys[]' "$CASE_HARNESSES_FILE" | sort
}

registry_provider_exists() {
  jq -e --arg id "$1" '.providers[$id] != null' "$CASE_PROVIDERS_FILE" >/dev/null 2>&1
}

registry_harness_exists() {
  jq -e --arg id "$1" '.harnesses[$id] != null' "$CASE_HARNESSES_FILE" >/dev/null 2>&1
}

registry_provider_get() {
  jq -c --arg id "$1" '.providers[$id] // empty' "$CASE_PROVIDERS_FILE"
}

registry_harness_get() {
  jq -c --arg id "$1" '.harnesses[$id] // empty' "$CASE_HARNESSES_FILE"
}

registry_provider_field() {
  local id="$1"
  local field="$2"
  jq -r --arg id "$id" --arg field "$field" '.providers[$id][$field] // empty' "$CASE_PROVIDERS_FILE"
}

registry_provider_json_field() {
  local id="$1"
  local field="$2"
  jq -c --arg id "$id" --arg field "$field" '.providers[$id][$field] // empty' "$CASE_PROVIDERS_FILE"
}

registry_harness_field() {
  local id="$1"
  local field="$2"
  jq -r --arg id "$id" --arg field "$field" '.harnesses[$id][$field] // empty' "$CASE_HARNESSES_FILE"
}

registry_harness_json_field() {
  local id="$1"
  local field="$2"
  jq -c --arg id "$id" --arg field "$field" '.harnesses[$id][$field] // empty' "$CASE_HARNESSES_FILE"
}

registry_provider_has_style() {
  local id="$1"
  local style="$2"
  [[ "$(jq -r --arg id "$id" --arg style "$style" '.providers[$id].styles // [] | index($style) != null' "$CASE_PROVIDERS_FILE")" == "true" ]]
}

registry_harness_supports_style() {
  local id="$1"
  local style="$2"
  [[ "$(jq -r --arg id "$id" --arg style "$style" '.harnesses[$id].formats // [] | index($style) != null' "$CASE_HARNESSES_FILE")" == "true" ]]
}

registry_harness_requires_responses() {
  local id="$1"
  [[ "$(registry_harness_field "$id" requires_responses)" == "true" ]]
}

registry_compat_override() {
  local harness="$1"
  local provider="$2"
  jq -c --arg h "$harness" --arg p "$provider" '.overrides[$h][$p] // empty' "$CASE_COMPAT_FILE"
}

registry_bridge_note() {
  jq -r '.bridge_notes.claude_openai_bridge // empty' "$CASE_COMPAT_FILE"
}

registry_provider_name() {
  registry_provider_field "$1" name
}

registry_harness_name() {
  registry_harness_field "$1" name
}

registry_harness_binary() {
  registry_harness_field "$1" binary
}

registry_provider_custom() {
  [[ "$(registry_provider_field "$1" custom)" == "true" ]]
}

registry_provider_static_models() {
  registry_provider_json_field "$1" static_models
}
