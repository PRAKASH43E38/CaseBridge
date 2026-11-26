#!/usr/bin/env bash

ui_backend() {
  if [[ "$CASE_UI_MODE" != "auto" ]]; then
    printf '%s' "$CASE_UI_MODE"
    return
  fi
  if have gum; then
    printf 'gum'
  elif have fzf; then
    printf 'fzf'
  else
    printf 'raw'
  fi
}

ui_term_size() {
  local lines cols
  lines="$(tput lines 2>/dev/null || true)"
  cols="$(tput cols 2>/dev/null || true)"
  [[ "$lines" =~ ^[0-9]+$ ]] || lines="${LINES:-24}"
  [[ "$cols" =~ ^[0-9]+$ ]] || cols="${COLUMNS:-80}"
  printf '%s %s' "$lines" "$cols"
}

ui_clear() {
  if [[ -t 2 ]]; then
    printf '\033[H\033[2J' >&2
  fi
}

ui_header() {
  local title="$1"
  local subtitle="${2:-}"
  printf '\n%s%s%s\n' "$CASE_C_BOLD$CASE_C_CYAN" "$title" "$CASE_C_RESET" >&2
  if [[ -n "$subtitle" ]]; then
    printf '%s%s%s\n' "$CASE_C_DIM" "$subtitle" "$CASE_C_RESET" >&2
  fi
  printf '%s\n' "------------------------------------------------------------" >&2
}

ui_info() {
  printf '%s\n' "$*" >&2
}

ui_input() {
  local prompt="$1"
  local default="${2:-}"
  local value
  if [[ "$CASE_NONINTERACTIVE" == "1" || ! -t 0 ]]; then
    printf '%s' "$default"
    return 0
  fi
  if [[ "$(ui_backend)" == "gum" ]] && have gum; then
    if [[ -n "$default" ]]; then
      value="$(gum input --prompt "$prompt " --value "$default" 2>/dev/null)" || return 1
    else
      value="$(gum input --prompt "$prompt " 2>/dev/null)" || return 1
    fi
    printf '%s' "$value"
    return 0
  fi
  if [[ -n "$default" ]]; then
    read -r -p "$prompt [$default]: " value || return 1
    value="${value:-$default}"
  else
    read -r -p "$prompt: " value || return 1
  fi
  printf '%s' "$value"
}

ui_password() {
  local prompt="$1"
  local value
  if [[ "$CASE_NONINTERACTIVE" == "1" || ! -t 0 ]]; then
    read -r value || return 1
    printf '%s' "$value"
    return 0
  fi
  if [[ "$(ui_backend)" == "gum" ]] && have gum; then
    value="$(gum input --password --prompt "$prompt " 2>/dev/null)" || return 1
    printf '%s' "$value"
    return 0
  fi
  read -r -s -p "$prompt: " value || return 1
  printf '\n' >&2
  printf '%s' "$value"
}

ui_confirm() {
  local prompt="$1"
  local default="${2:-n}"
  if [[ "$CASE_YES" == "1" ]]; then
    return 0
  fi
  if [[ "$CASE_NONINTERACTIVE" == "1" || ! -t 0 ]]; then
    [[ "$default" == "y" ]]
    return
  fi
  if [[ "$(ui_backend)" == "gum" ]] && have gum; then
    if [[ "$default" == "y" ]]; then
      gum confirm --default=true --affirmative "Yes" --negative "No" "$prompt" >&2
    else
      gum confirm --default=false --affirmative "Yes" --negative "No" "$prompt" >&2
    fi
    return
  fi
  case_confirm "$prompt" "$default"
}

ui_pause() {
  case_pause
}

ui_read_lines() {
  local file="$1"
  local -n out_ref="$2"
  out_ref=()
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -n "$line" ]] && out_ref+=("$line")
  done <"$file"
}

ui_truncate() {
  local s="$1"
  local max="$2"
  if ((${#s} > max)); then
    if ((max > 3)); then
      printf '%s...' "${s:0:max-3}"
    else
      printf '%s' "${s:0:max}"
    fi
  else
    printf '%s' "$s"
  fi
}

ui_render_list() {
  local title="$1"
  local mode="$2"
  local filter="$3"
  local cursor="$4"
  local page_start="$5"
  local page_size="$6"
  local selected_count="$7"
  shift 7
  local -n view_ref="$1"
  shift
  local -n mark_ref="$1"
  local lines cols width
  read -r lines cols < <(ui_term_size)
  width=$((cols - 10))
  ((width < 20)) && width=20
  ui_clear
  ui_header "$title"
  if [[ -n "$filter" ]]; then
    printf '%sFilter:%s %s\n' "$CASE_C_DIM" "$CASE_C_RESET" "$filter" >&2
  fi
  local total="${#view_ref[@]}"
  local page_end=$((page_start + page_size))
  ((page_end > total)) && page_end=$total
  local i idx item marker pointer
  for ((i = page_start; i < page_end; i++)); do
    idx="${view_ref[$i]}"
    item="${ITEMS[$idx]}"
    pointer="  "
    if ((i == cursor)); then
      pointer="${CASE_C_CYAN}> ${CASE_C_RESET}"
    fi
    if [[ "$mode" == "multi" ]]; then
      if [[ "${mark_ref[$idx]:-0}" == "1" ]]; then
        marker="${CASE_C_GREEN}[x]${CASE_C_RESET}"
      else
        marker="${CASE_C_DIM}[ ]${CASE_C_RESET}"
      fi
      printf '%b%b %s\n' "$pointer" "$marker" "$(ui_truncate "$item" "$width")" >&2
    else
      printf '%b%s\n' "$pointer" "$(ui_truncate "$item" "$width")" >&2
    fi
  done
  if ((total == 0)); then
    printf '%s  (no matches)%s\n' "$CASE_C_DIM" "$CASE_C_RESET" >&2
  fi
  local page=1 pages=1
  if ((total > 0)); then
    page=$((page_start / page_size + 1))
    pages=$(((total + page_size - 1) / page_size))
  fi
  printf '\n%sPage %d/%d  Items %d  %s%s\n' "$CASE_C_DIM" "$page" "$pages" "$total" "$([[ "$mode" == "multi" ]] && printf 'Selected %d  ' "$selected_count")" "$CASE_C_RESET" >&2
  if [[ "$mode" == "multi" ]]; then
    printf '%sUp/Down move  Space toggle  Enter confirm  Esc cancel  / filter  x clear  a all  n none  PgUp/PgDn page%s\n' "$CASE_C_DIM" "$CASE_C_RESET" >&2
  else
    printf '%sUp/Down move  Enter select  Esc cancel  / filter  x clear  PgUp/PgDn page%s\n' "$CASE_C_DIM" "$CASE_C_RESET" >&2
  fi
}

ui_filtered_indices() {
  local filter="$1"
  local -n src="$2"
  local -n dst="$3"
  dst=()
  local i
  local needle="${filter,,}"
  for i in "${!src[@]}"; do
    if [[ -z "$needle" || "${src[$i],,}" == *"$needle"* ]]; then
      dst+=("$i")
    fi
  done
}

ui_select_file() {
  local title="$1"
  local items_file="$2"
  local default_index="${3:-0}"
  local -a ITEMS=()
  ui_read_lines "$items_file" ITEMS
  if ((${#ITEMS[@]} == 0)); then
    log_error "No items to select for: $title"
    return 1
  fi
  if [[ "$CASE_NONINTERACTIVE" == "1" || ! -t 0 || ! -t 2 ]]; then
    local i choice
    printf '%s\n' "$title" >&2
    for i in "${!ITEMS[@]}"; do
      printf '  %d) %s\n' "$((i + 1))" "${ITEMS[$i]}" >&2
    done
    read -r choice || choice=""
    choice="$(trim "$choice")"
    [[ -z "$choice" ]] && choice=$((default_index + 1))
    if ! [[ "$choice" =~ ^[0-9]+$ ]] || ((choice < 1 || choice > ${#ITEMS[@]})); then
      log_error "Invalid selection: $choice"
      return 1
    fi
    printf '%s' "${ITEMS[$((choice - 1))]}"
    return 0
  fi
  local -a view=()
  local filter="" cursor=0 page_start=0 page_size
  local lines _cols
  read -r lines _cols < <(ui_term_size)
  page_size=$((lines - 10))
  ((page_size < 5)) && page_size=5
  ((page_size > 18)) && page_size=18
  cursor="$default_index"
  ((cursor < 0)) && cursor=0
  ((cursor >= ${#ITEMS[@]})) && cursor=$((${#ITEMS[@]} - 1))
  local key esc1 esc2
  while true; do
    ui_filtered_indices "$filter" ITEMS view
    local total="${#view[@]}"
    if ((total > 0 && cursor >= total)); then
      cursor=$((total - 1))
    fi
    if ((cursor < 0)); then
      cursor=0
    fi
    page_start=$((cursor / page_size * page_size))
    ui_render_list "$title" "single" "$filter" "$cursor" "$page_start" "$page_size" 0 view ITEMS
    IFS= read -rsn1 key || return 1
    case "$key" in
      $'\x1b')
        esc1=""
        esc2=""
        IFS= read -rsn1 -t 0.05 esc1 || true
        if [[ "$esc1" == "[" ]]; then
          IFS= read -rsn1 -t 0.05 esc2 || true
          case "$esc2" in
            A) ((cursor > 0)) && cursor=$((cursor - 1)) ;;
            B) ((cursor < total - 1)) && cursor=$((cursor + 1)) ;;
            H) cursor=0 ;;
            F) cursor=$((total - 1)) ;;
            5) IFS= read -rsn1 -t 0.05 _ || true; page_start=$((page_start - page_size)); ((page_start < 0)) && page_start=0; cursor="$page_start" ;;
            6) IFS= read -rsn1 -t 0.05 _ || true; page_start=$((page_start + page_size)); ((page_start >= total)) && page_start=$((total - 1)); cursor="$page_start" ;;
          esac
        else
          return 1
        fi
        ;;
      "")
        if ((total > 0)); then
          printf '%s' "${ITEMS[${view[$cursor]}]}"
          return 0
        fi
        ;;
      " ")
        ;;
      k) ((cursor > 0)) && cursor=$((cursor - 1)) ;;
      j) ((cursor < total - 1)) && cursor=$((cursor + 1)) ;;
      g) cursor=0 ;;
      G) cursor=$((total - 1)) ;;
      /)
        filter="$(ui_input "Filter" "$filter")" || filter=""
        cursor=0
        ;;
      x) filter=""; cursor=0 ;;
      n) page_start=$((page_start + page_size)); ((page_start >= total)) && page_start=$((total - 1)); cursor="$page_start" ;;
      p) page_start=$((page_start - page_size)); ((page_start < 0)) && page_start=0; cursor="$page_start" ;;
    esac
  done
}

ui_multiselect_file() {
  local title="$1"
  local items_file="$2"
  local selected_file="${3:-}"
  local -a ITEMS=()
  local -a selected_init=()
  ui_read_lines "$items_file" ITEMS
  if [[ -n "$selected_file" && -f "$selected_file" ]]; then
    ui_read_lines "$selected_file" selected_init
  fi
  if ((${#ITEMS[@]} == 0)); then
    log_error "No items to select for: $title"
    return 1
  fi
  local -A mark=()
  local item
  for item in "${selected_init[@]}"; do
    mark["$item"]=1
  done
  if [[ "$CASE_NONINTERACTIVE" == "1" || ! -t 0 || ! -t 2 ]]; then
    local i choice
    printf '%s\n' "$title" >&2
    for i in "${!ITEMS[@]}"; do
      local marker=" "
      [[ "${mark[${ITEMS[$i]}]:-0}" == "1" ]] && marker="x"
      printf '  %d) [%s] %s\n' "$((i + 1))" "$marker" "${ITEMS[$i]}" >&2
    done
    printf 'Select numbers (space/comma separated, ranges ok, all, none): ' >&2
    read -r choice || choice=""
    choice="$(trim "$choice")"
    if [[ -z "$choice" ]]; then
      for item in "${selected_init[@]}"; do printf '%s\n' "$item"; done
      return 0
    fi
    if [[ "${choice,,}" == "none" ]]; then
      return 0
    fi
    if [[ "${choice,,}" == "all" ]]; then
      for item in "${ITEMS[@]}"; do printf '%s\n' "$item"; done
      return 0
    fi
    local -A picked=()
    local token a b n
    choice="${choice//,/ }"
    for token in $choice; do
      if [[ "$token" =~ ^([0-9]+)-([0-9]+)$ ]]; then
        a="${BASH_REMATCH[1]}"
        b="${BASH_REMATCH[2]}"
        ((a > b)) && { n=$a; a=$b; b=$n; }
        for ((n = a; n <= b; n++)); do picked["$n"]=1; done
      elif [[ "$token" =~ ^[0-9]+$ ]]; then
        picked["$token"]=1
      else
        log_error "Invalid selection token: $token"
        return 1
      fi
    done
    for n in "${!picked[@]}"; do
      if ((n < 1 || n > ${#ITEMS[@]})); then
        log_error "Selection out of range: $n"
        return 1
      fi
    done
    for i in "${!ITEMS[@]}"; do
      [[ "${picked[$((i + 1))]:-0}" == "1" ]] && printf '%s\n' "${ITEMS[$i]}"
    done
    return 0
  fi
  local -a view=()
  local filter="" cursor=0 page_start=0 page_size
  local lines _cols
  read -r lines _cols < <(ui_term_size)
  page_size=$((lines - 10))
  ((page_size < 5)) && page_size=5
  ((page_size > 18)) && page_size=18
  local key esc1 esc2
  while true; do
    ui_filtered_indices "$filter" ITEMS view
    local total="${#view[@]}"
    if ((total > 0 && cursor >= total)); then cursor=$((total - 1)); fi
    if ((cursor < 0)); then cursor=0; fi
    page_start=$((cursor / page_size * page_size))
    local selected_count=0 idx
    for idx in "${!ITEMS[@]}"; do
      [[ "${mark[$idx]:-0}" == "1" ]] && selected_count=$((selected_count + 1))
    done
    ui_render_list "$title" "multi" "$filter" "$cursor" "$page_start" "$page_size" "$selected_count" view mark
    IFS= read -rsn1 key || return 1
    case "$key" in
      $'\x1b')
        esc1=""
        esc2=""
        IFS= read -rsn1 -t 0.05 esc1 || true
        if [[ "$esc1" == "[" ]]; then
          IFS= read -rsn1 -t 0.05 esc2 || true
          case "$esc2" in
            A) ((cursor > 0)) && cursor=$((cursor - 1)) ;;
            B) ((cursor < total - 1)) && cursor=$((cursor + 1)) ;;
            H) cursor=0 ;;
            F) cursor=$((total - 1)) ;;
            5) IFS= read -rsn1 -t 0.05 _ || true; page_start=$((page_start - page_size)); ((page_start < 0)) && page_start=0; cursor="$page_start" ;;
            6) IFS= read -rsn1 -t 0.05 _ || true; page_start=$((page_start + page_size)); ((page_start >= total)) && page_start=$((total - 1)); cursor="$page_start" ;;
          esac
        else
          return 1
        fi
        ;;
      "")
        local out_count=0
        for idx in "${!ITEMS[@]}"; do
          [[ "${mark[$idx]:-0}" == "1" ]] && out_count=$((out_count + 1))
        done
        if ((out_count == 0)); then
          log_warn "No items selected"
          return 1
        fi
        for idx in "${!ITEMS[@]}"; do
          [[ "${mark[$idx]:-0}" == "1" ]] && printf '%s\n' "${ITEMS[$idx]}"
        done
        return 0
        ;;
      " ")
        if ((total > 0)); then
          idx="${view[$cursor]}"
          if [[ "${mark[$idx]:-0}" == "1" ]]; then
            unset 'mark[$idx]'
          else
            mark["$idx"]=1
          fi
          ((cursor < total - 1)) && cursor=$((cursor + 1))
        fi
        ;;
      k) ((cursor > 0)) && cursor=$((cursor - 1)) ;;
      j) ((cursor < total - 1)) && cursor=$((cursor + 1)) ;;
      g) cursor=0 ;;
      G) cursor=$((total - 1)) ;;
      /)
        filter="$(ui_input "Filter" "$filter")" || filter=""
        cursor=0
        ;;
      x) filter=""; cursor=0 ;;
      a)
        for idx in "${view[@]}"; do mark["$idx"]=1; done
        ;;
      n)
        for idx in "${view[@]}"; do unset 'mark[$idx]'; done
        ;;
      P) page_start=$((page_start - page_size)); ((page_start < 0)) && page_start=0; cursor="$page_start" ;;
      N) page_start=$((page_start + page_size)); ((page_start >= total)) && page_start=$((total - 1)); cursor="$page_start" ;;
    esac
  done
}
