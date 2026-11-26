#!/usr/bin/env bash

state_default_json() {
  jq -n --arg ts "$(case_now)" '{
    version: 1,
    created_at: $ts,
    updated_at: $ts,
    harnesses: {},
    providers: {},
    settings: {
      tool_call_default: "unknown",
      auto_backup: true
    }
  }'
}

state_init() {
  case_init_dirs || return 1
  if [[ ! -f "$CASE_STATE_FILE" ]]; then
    state_default_json | atomic_write "$CASE_STATE_FILE" 600 || return 1
    return 0
  fi
  if ! json_valid "$CASE_STATE_FILE"; then
    local backup
    backup="$CASE_STATE_FILE.corrupt-$(date +%Y%m%d-%H%M%S)"
    cp -p "$CASE_STATE_FILE" "$backup" 2>/dev/null || true
    log_warn "State file was invalid; backed up to $backup and reinitialized"
    state_default_json | atomic_write "$CASE_STATE_FILE" 600 || return 1
    return 0
  fi
  ensure_secure_file "$CASE_STATE_FILE"
  if ! jq -e '(.version | type == "number") and (.providers | type == "object") and (.harnesses | type == "object")' "$CASE_STATE_FILE" >/dev/null 2>&1; then
    local backup
    backup="$CASE_STATE_FILE.invalid-$(date +%Y%m%d-%H%M%S)"
    cp -p "$CASE_STATE_FILE" "$backup" 2>/dev/null || true
    log_warn "State file schema was invalid; backed up to $backup and reinitialized"
    state_default_json | atomic_write "$CASE_STATE_FILE" 600 || return 1
  fi
}

state_mutate() {
  local filter="$1"
  shift
  state_init || return 1
  local lock_fd=9
  local tmp rc
  (
    if have flock; then
      eval "exec $lock_fd>\"\$CASE_LOCK_FILE\""
      flock -w 10 "$lock_fd" || exit 1
    fi
    tmp="$(mktemp "$CASE_DATA_DIR/.state-tmp.XXXXXX")" || exit 1
    if jq "$@" "$filter" "$CASE_STATE_FILE" >"$tmp"; then
      jq --arg ts "$(case_now)" '.updated_at = $ts' "$tmp" >"$tmp.2" && mv -f "$tmp.2" "$tmp"
      chmod 600 "$tmp" 2>/dev/null || true
      mv -f "$tmp" "$CASE_STATE_FILE"
      rc=0
    else
      rm -f "$tmp"
      rc=1
    fi
    if have flock; then
      flock -u "$lock_fd" 2>/dev/null || true
      eval "exec $lock_fd>&-"
    fi
    exit "$rc"
  )
}

state_get() {
  local filter="${!#}"
  local -a jq_args=("${@:1:$#-1}")
  state_init >/dev/null 2>&1 || return 1
  jq -r "${jq_args[@]}" "$filter" "$CASE_STATE_FILE" 2>/dev/null
}

state_get_raw() {
  local filter="${!#}"
  local -a jq_args=("${@:1:$#-1}")
  state_init >/dev/null 2>&1 || return 1
  jq -c "${jq_args[@]}" "$filter" "$CASE_STATE_FILE" 2>/dev/null
}

state_provider_exists() {
  local id="$1"
  [[ "$(state_get_raw --arg id "$id" '.providers[$id] // empty')" != "" ]]
}

state_provider_get() {
  local id="$1"
  state_get_raw --arg id "$id" '.providers[$id] // empty'
}

state_provider_field() {
  local id="$1"
  local field="$2"
  state_get --arg id "$id" --arg field "$field" '.providers[$id][$field] // empty'
}

state_provider_ensure() {
  local id="$1"
  local name="${2:-$id}"
  state_mutate '
    .providers[$id] = (.providers[$id] // {}) |
    .providers[$id].id = $id |
    .providers[$id].name = (.providers[$id].name // $name) |
    .providers[$id].models = (.providers[$id].models // []) |
    .providers[$id].selected_models = (.providers[$id].selected_models // []) |
    .providers[$id].created_at = (.providers[$id].created_at // $ts)
  ' --arg id "$id" --arg name "$name" --arg ts "$(case_now)"
}

state_provider_set_json() {
  local id="$1"
  local json="$2"
  if ! json_valid_string "$json"; then
    log_error "Invalid JSON while saving provider '$id'"
    return 1
  fi
  state_mutate '.providers[$id] = $v' --arg id "$id" --argjson v "$json"
}

state_provider_set_field() {
  local id="$1"
  local field="$2"
  local value="$3"
  state_mutate '.providers[$id][$field] = $v' --arg id "$id" --arg field "$field" --arg v "$value"
}

state_provider_set_field_json() {
  local id="$1"
  local field="$2"
  local value_json="$3"
  state_mutate '.providers[$id][$field] = $v' --arg id "$id" --arg field "$field" --argjson v "$value_json"
}

state_provider_set_models() {
  local id="$1"
  local models_json="$2"
  state_mutate '.providers[$id].models = ($v | unique)' --arg id "$id" --argjson v "$models_json"
}

state_provider_set_selected() {
  local id="$1"
  local models_json="$2"
  state_mutate '.providers[$id].selected_models = ($v | unique)' --arg id "$id" --argjson v "$models_json"
}

state_provider_get_models() {
  local id="$1"
  state_get_raw --arg id "$id" '.providers[$id].models // []'
}

state_provider_get_selected() {
  local id="$1"
  state_get_raw --arg id "$id" '.providers[$id].selected_models // []'
}

state_provider_selected_add() {
  local id="$1"
  local model="$2"
  state_mutate '.providers[$id].selected_models = ((.providers[$id].selected_models // []) + [$m] | unique)' --arg id "$id" --arg m "$model"
}

state_provider_selected_remove() {
  local id="$1"
  local model="$2"
  state_mutate '.providers[$id].selected_models = ((.providers[$id].selected_models // []) - [$m])' --arg id "$id" --arg m "$model"
}

state_harness_get() {
  local id="$1"
  state_get_raw --arg id "$id" '.harnesses[$id] // empty'
}

state_harness_field() {
  local id="$1"
  local field="$2"
  state_get --arg id "$id" --arg field "$field" '.harnesses[$id][$field] // empty'
}

state_harness_set_profile() {
  local id="$1"
  local provider="$2"
  local model="$3"
  local small="${4:-}"
  state_mutate '
    .harnesses[$id] = (.harnesses[$id] // {}) |
    .harnesses[$id].provider = $provider |
    .harnesses[$id].model = $model |
    .harnesses[$id].small_model = $small |
    .harnesses[$id].updated_at = $ts
  ' --arg id "$id" --arg provider "$provider" --arg model "$model" --arg small "$small" --arg ts "$(case_now)"
}

state_harness_clear() {
  local id="$1"
  state_mutate 'del(.harnesses[$id])' --arg id "$id"
}

state_setting_get() {
  local key="$1"
  state_get --arg key "$key" '.settings[$key] // empty'
}

state_setting_set() {
  local key="$1"
  local value="$2"
  state_mutate '.settings[$key] = $v' --arg key "$key" --arg v "$value"
}

state_reset() {
  local backup
  backup="$CASE_STATE_FILE.reset-$(date +%Y%m%d-%H%M%S)"
  [[ -f "$CASE_STATE_FILE" ]] && cp -p "$CASE_STATE_FILE" "$backup" 2>/dev/null || true
  state_default_json | atomic_write "$CASE_STATE_FILE" 600
}
