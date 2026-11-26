#!/usr/bin/env bash

model_id_valid() {
  local id="$1"
  [[ -n "$id" ]] || return 1
  [[ "$id" =~ ^[^[:space:][:cntrl:]]+$ ]]
}

models_list() {
  local id="$1"
  registry_provider_exists "$id" || { log_error "Unknown provider: $id"; return 1; }
  local models selected
  models="$(state_provider_get_models "$id")"
  selected="$(state_provider_get_selected "$id")"
  if [[ "$(jq 'length' <<<"$models")" == "0" ]]; then
    log_warn "No cached models for '$id'. Run: case.sh models discover $id"
    return 1
  fi
  local -A sel=()
  local m
  while IFS= read -r m; do
    [[ -n "$m" ]] && sel["$m"]=1
  done < <(jq -r '.[]' <<<"$selected")
  printf '%-4s %s\n' "SEL" "MODEL" >&2
  printf '%-4s %s\n' "---" "-----" >&2
  while IFS= read -r m; do
    [[ -z "$m" ]] && continue
    if [[ "${sel[$m]:-0}" == "1" ]]; then
      printf '%s[x]%s  %s\n' "$CASE_C_GREEN" "$CASE_C_RESET" "$m" >&2
    else
      printf '%s[ ]%s  %s\n' "$CASE_C_DIM" "$CASE_C_RESET" "$m" >&2
    fi
  done < <(jq -r '.[]' <<<"$models")
}

models_select() {
  local id="$1"
  registry_provider_exists "$id" || { log_error "Unknown provider: $id"; return 1; }
  provider_configured "$id" || { log_error "Provider '$id' is not configured"; return 1; }
  local models
  models="$(state_provider_get_models "$id")"
  if [[ "$(jq 'length' <<<"$models")" == "0" ]]; then
    log_info "No cached models; discovering..."
    models_discover "$id" >/dev/null || true
    models="$(state_provider_get_models "$id")"
  fi
  if [[ "$(jq 'length' <<<"$models")" == "0" ]]; then
    log_warn "No models available. Enter a model ID manually."
    models_add "$id" || return 1
    return 0
  fi
  local items_file selected_file chosen
  items_file="$(mktemp "${TMPDIR:-/tmp}/case-models-items.XXXXXX")"
  selected_file="$(mktemp "${TMPDIR:-/tmp}/case-models-selected.XXXXXX")"
  jq -r '.[]' <<<"$models" >"$items_file"
  state_provider_get_selected "$id" | jq -r '.[]' >"$selected_file"
  if ! chosen="$(ui_multiselect_file "Select models for $id (Space toggles, Enter confirms)" "$items_file" "$selected_file")"; then
    rm -f "$items_file" "$selected_file"
    log_info "Model selection cancelled"
    return 1
  fi
  local chosen_json
  chosen_json="$(printf '%s\n' "$chosen" | jq -R -s 'split("\n") | map(select(length > 0)) | unique')"
  state_provider_set_selected "$id" "$chosen_json"
  rm -f "$items_file" "$selected_file"
  log_success "Saved $(jq 'length' <<<"$chosen_json") selected model(s) for '$id'"
  printf '%s\n' "$chosen"
}

models_add() {
  local id="$1"
  local model="${2:-}"
  registry_provider_exists "$id" || { log_error "Unknown provider: $id"; return 1; }
  if [[ -z "$model" ]]; then
    model="$(ui_input "Model ID for $id")" || return 1
  fi
  model="$(trim "$model")"
  if ! model_id_valid "$model"; then
    log_error "Invalid model ID"
    return 1
  fi
  state_provider_ensure "$id" "$(registry_provider_name "$id")"
  local models selected models_json selected_json
  models="$(state_provider_get_models "$id")"
  selected="$(state_provider_get_selected "$id")"
  models_json="$(jq -c --arg m "$model" '. + [$m] | unique' <<<"$models")"
  selected_json="$(jq -c --arg m "$model" '. + [$m] | unique' <<<"$selected")"
  state_provider_set_models "$id" "$models_json"
  state_provider_set_selected "$id" "$selected_json"
  log_success "Registered model '$model' for '$id'"
  printf '%s\n' "$model"
}

models_set_selected() {
  local id="$1"
  shift
  registry_provider_exists "$id" || { log_error "Unknown provider: $id"; return 1; }
  local model
  local -a models=()
  for model in "$@"; do
    model="$(trim "$model")"
    model_id_valid "$model" || { log_error "Invalid model ID: $model"; return 1; }
    models+=("$model")
  done
  if ((${#models[@]} == 0)); then
    log_error "At least one model ID is required"
    return 1
  fi
  state_provider_ensure "$id" "$(registry_provider_name "$id")"
  local existing models_json selected_json
  existing="$(state_provider_get_models "$id")"
  models_json="$(printf '%s\n' "${models[@]}" | jq -R -s --argjson existing "$existing" 'split("\n") | map(select(length > 0)) | ($existing + .) | unique')"
  selected_json="$(printf '%s\n' "${models[@]}" | jq -R -s 'split("\n") | map(select(length > 0)) | unique')"
  state_provider_set_models "$id" "$models_json"
  state_provider_set_selected "$id" "$selected_json"
  log_success "Set $(jq 'length' <<<"$selected_json") selected model(s) for '$id'"
}

models_choose_active() {
  local harness="$1"
  local id="$2"
  local selected
  selected="$(state_provider_get_selected "$id")"
  if [[ "$(jq 'length' <<<"$selected")" == "0" ]]; then
    log_error "No models selected for provider '$id'"
    return 1
  fi
  local items_file model small_model
  items_file="$(mktemp "${TMPDIR:-/tmp}/case-active.XXXXXX")"
  jq -r '.[]' <<<"$selected" >"$items_file"
  model="$(ui_select_file "Default model for $harness ($id)" "$items_file")" || { rm -f "$items_file"; return 1; }
  rm -f "$items_file"
  small_model=""
  if [[ "$harness" == "claude" || "$harness" == "opencode" ]]; then
    if [[ "$(jq 'length' <<<"$selected")" -gt 1 ]]; then
      if ui_confirm "Choose a separate small/fast model?" "n"; then
        small_model="$(ui_select_file "Small/fast model for $harness" <(jq -r '.[]' <<<"$selected"))" || small_model=""
      fi
    fi
  fi
  state_harness_set_profile "$harness" "$id" "$model" "$small_model"
  log_success "Active profile: $harness -> $id/$model${small_model:+ (small: $small_model)}"
}

models_active_model() {
  local harness="$1"
  state_harness_field "$harness" model
}

models_active_provider() {
  local harness="$1"
  state_harness_field "$harness" provider
}

models_active_small() {
  local harness="$1"
  state_harness_field "$harness" small_model
}
