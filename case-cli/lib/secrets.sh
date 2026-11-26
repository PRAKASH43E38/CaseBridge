#!/usr/bin/env bash

secret_keyring_available() {
  [[ "${CASE_SECRET_BACKEND:-auto}" == "file" ]] && return 1
  have secret-tool || return 1
  [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]] || return 1
  return 0
}

secret_file_path() {
  local id="$1"
  printf '%s/%s.key' "$CASE_SECRETS_DIR" "$id"
}

secret_key_valid() {
  local key="$1"
  [[ -n "$key" ]] || return 1
  [[ "$key" == *$'\n'* || "$key" == *$'\r'* ]] && return 1
  [[ "$key" =~ ^[[:space:]]*$ ]] && return 1
  return 0
}

secret_set() {
  local id="$1"
  local key="$2"
  case_init_dirs || return 1
  if ! secret_key_valid "$key"; then
    log_error "Refusing to store an empty or multi-line credential"
    return 1
  fi
  if secret_keyring_available; then
    if printf '%s' "$key" | timeout 15 secret-tool store --label="Case CLI: $id" service case-cli account "provider:$id" >/dev/null 2>&1; then
      if timeout 10 secret-tool lookup service case-cli account "provider:$id" >/dev/null 2>&1; then
        rm -f "$(secret_file_path "$id")"
        log_debug "Stored credential for '$id' in the system keyring"
        return 0
      fi
    fi
    log_warn "System keyring storage failed; falling back to a protected file"
  fi
  printf '%s' "$key" | atomic_write "$(secret_file_path "$id")" 600 || return 1
  log_debug "Stored credential for '$id' in a protected file"
}

secret_get() {
  local id="$1"
  local file
  file="$(secret_file_path "$id")"
  if [[ -f "$file" ]]; then
    if ! path_permissions_secure "$file"; then
      log_warn "Credential file for '$id' had insecure permissions; tightening to 0600"
      chmod 600 "$file" 2>/dev/null || true
    fi
    cat "$file"
    return 0
  fi
  if secret_keyring_available; then
    timeout 10 secret-tool lookup service case-cli account "provider:$id" 2>/dev/null
    return $?
  fi
  return 1
}

secret_exists() {
  local id="$1"
  local file
  file="$(secret_file_path "$id")"
  [[ -s "$file" ]] && return 0
  if secret_keyring_available; then
    timeout 10 secret-tool lookup service case-cli account "provider:$id" >/dev/null 2>&1 && return 0
  fi
  return 1
}

secret_delete() {
  local id="$1"
  local removed=1
  local file
  file="$(secret_file_path "$id")"
  if [[ -f "$file" ]]; then
    rm -f "$file" && removed=0
  fi
  if secret_keyring_available; then
    timeout 10 secret-tool clear service case-cli account "provider:$id" >/dev/null 2>&1 && removed=0
  fi
  return "$removed"
}

secret_backend_for() {
  local id="$1"
  if [[ -s "$(secret_file_path "$id")" ]]; then
    printf 'file'
  elif secret_keyring_available && timeout 10 secret-tool lookup service case-cli account "provider:$id" >/dev/null 2>&1; then
    printf 'keyring'
  else
    printf 'none'
  fi
}

secret_mask() {
  local id="$1"
  local key
  key="$(secret_get "$id" 2>/dev/null)" || {
    printf 'not set'
    return 0
  }
  redact_secret "$key"
}

secret_list_files() {
  local file
  [[ -d "$CASE_SECRETS_DIR" ]] || return 0
  for file in "$CASE_SECRETS_DIR"/*.key; do
    [[ -e "$file" ]] || continue
    basename "$file" .key
  done
}
