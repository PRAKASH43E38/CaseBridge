#!/usr/bin/env bash

launch_harness() {
  local harness="$1"
  shift
  registry_harness_exists "$harness" || { log_error "Unknown harness: $harness"; return 1; }
  harness_require "$harness" || return 1
  local provider model small
  provider="$(models_active_provider "$harness")"
  model="$(models_active_model "$harness")"
  small="$(models_active_small "$harness")"
  if [[ -z "$provider" || -z "$model" ]]; then
    log_error "Harness '$harness' is not configured. Run: case.sh configure $harness"
    return 1
  fi
  if ! provider_configured "$provider"; then
    log_error "Provider '$provider' is not configured. Run: case.sh providers configure $provider"
    return 1
  fi
  compat_validate "$harness" "$provider" 0 || return 1
  local config
  config="$(config_generate "$harness")" || return 1
  log_debug "Generated configuration: $config"
  config_assert_no_secret "$harness" || return 1
  harness_launch "$harness" "$@"
}
