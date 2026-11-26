#!/usr/bin/env bash

harness_binary() {
  registry_harness_binary "$1"
}

harness_installed() {
  local id="$1"
  local bin
  bin="$(harness_binary "$id")"
  [[ -n "$bin" ]] && have "$bin"
}

harness_version() {
  local id="$1"
  local bin
  bin="$(harness_binary "$id")"
  [[ -n "$bin" ]] || { printf 'unknown'; return 1; }
  have "$bin" || { printf 'not installed'; return 1; }
  local -a args=()
  local arg
  while IFS= read -r arg; do
    [[ -n "$arg" ]] && args+=("$arg")
  done < <(registry_harness_json_field "$id" version_args | jq -r '.[]?' 2>/dev/null)
  local out
  out="$(timeout 15 "$bin" "${args[@]}" 2>&1 | head -n1 | tr -d '\r')" || out="unknown"
  [[ -n "$out" ]] || out="unknown"
  printf '%s' "$out"
}

harness_require() {
  local id="$1"
  registry_harness_exists "$id" || { log_error "Unknown harness: $id"; return 1; }
  if ! harness_installed "$id"; then
    local hint
    hint="$(registry_harness_field "$id" install_hint)"
    log_error "Harness '$id' is not installed (command: $(harness_binary "$id"))"
    [[ -n "$hint" ]] && log_error "Install hint: $hint"
    return 1
  fi
  return 0
}

harness_list() {
  local ids id name bin installed version formats
  ids="$(registry_harness_ids)"
  printf '%-12s %-18s %-10s %-12s %s\n' "HARNESS" "NAME" "INSTALLED" "VERSION" "FORMATS" >&2
  printf '%-12s %-18s %-10s %-12s %s\n' "------------" "------------------" "----------" "------------" "-------" >&2
  for id in $ids; do
    name="$(registry_harness_name "$id")"
    bin="$(harness_binary "$id")"
    if harness_installed "$id"; then
      installed="yes"
      version="$(harness_version "$id")"
    else
      installed="no"
      version="-"
    fi
    formats="$(registry_harness_json_field "$id" formats | jq -r 'join(",")' 2>/dev/null)"
    printf '%-12s %-18s %-10s %-12s %s\n' "$id" "$name" "$installed" "$version" "$formats" >&2
    printf '  %s%s%s\n' "$CASE_C_DIM" "$bin" "$CASE_C_RESET" >&2
  done
}

harness_generated_dir() {
  local id="$1"
  printf '%s/%s' "$CASE_GENERATED_DIR" "$id"
}

harness_generate() {
  local id="$1"
  registry_harness_exists "$id" || { log_error "Unknown harness: $id"; return 1; }
  local fn="adapter_${id}_generate"
  if ! declare -F "$fn" >/dev/null 2>&1; then
    log_error "No adapter implementation for harness '$id'"
    return 1
  fi
  "$fn"
}

harness_launch() {
  local id="$1"
  shift
  registry_harness_exists "$id" || { log_error "Unknown harness: $id"; return 1; }
  local fn="adapter_${id}_launch"
  if ! declare -F "$fn" >/dev/null 2>&1; then
    log_error "No launch implementation for harness '$id'"
    return 1
  fi
  "$fn" "$@"
}

harness_active_profile() {
  local id="$1"
  local provider model small
  provider="$(models_active_provider "$id")"
  model="$(models_active_model "$id")"
  small="$(models_active_small "$id")"
  if [[ -z "$provider" || -z "$model" ]]; then
    return 1
  fi
  printf '%s\x1f%s\x1f%s' "$provider" "$model" "$small"
}

harness_supported_providers() {
  local id="$1"
  local p status
  local ids
  ids="$(registry_provider_ids)"
  for p in $ids; do
    status="$(compat_status "$id" "$p" 2>/dev/null | cut -f1)"
    case "$status" in
      supported|conditional) printf '%s\t%s\n' "$p" "$status" ;;
    esac
  done
}

harness_provider_choices() {
  local id="$1"
  local include_all="${2:-0}"
  local p status name
  local ids
  ids="$(registry_provider_ids)"
  for p in $ids; do
    status="$(compat_status "$id" "$p" 2>/dev/null | cut -f1)"
    if [[ "$include_all" == "1" || "$status" == "supported" || "$status" == "conditional" ]]; then
      name="$(registry_provider_name "$p")"
      printf '%s\t%s\t%s\n' "$p" "$name" "$status"
    fi
  done
}
