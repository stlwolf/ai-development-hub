#!/usr/bin/env bash
# pane.sh - Pane operations for wez CLI
#
# Sourced by bin/wez. Not intended for standalone execution.
# Layout: helper functions at top, dispatcher (wez_cmd_pane) at bottom.
# Naming: wez_* for public, _wez_* for private.

# --- Helper functions ---

_wez_pane_exists() {
  local pane_id="$1"
  [[ "$pane_id" =~ ^[0-9]+$ ]] || return 1
  local json
  if ! json=$(wezterm cli --no-auto-start list --format json 2>/dev/null); then
    return 1
  fi
  if command -v jq >/dev/null 2>&1; then
    if jq -e --arg id "$pane_id" 'map(select((.pane_id | tostring) == $id)) | length > 0' <<< "$json" >/dev/null 2>&1; then
      return 0
    else
      return 1
    fi
  else
    if [[ "$json" == *"\"pane_id\":${pane_id},"* ]] \
      || [[ "$json" == *"\"pane_id\":${pane_id}}"* ]] \
      || [[ "$json" == *"\"pane_id\": ${pane_id},"* ]] \
      || [[ "$json" == *"\"pane_id\": ${pane_id}}"* ]]; then
      return 0
    else
      return 1
    fi
  fi
}

_wez_strip_trailing_blank() {
  awk '
    { lines[++n] = $0 }
    END {
      while (n > 0 && lines[n] ~ /^[[:space:]]*$/) n--
      for (i = 1; i <= n; i++) print lines[i]
    }
  '
}

# _wez_strip_ansi: removed (was dormant and BSD sed incompatible).
# Re-implement in awk when --raw post-processing is needed.

# --- Split targeting resolution (DJ-8) ---

# Resolve the "self" pane id from the WEZTERM_PANE environment variable (MVP).
# TTY reverse-lookup is out of scope (future).
# Outputs:
#   stdout: numeric pane id on success
# Returns:
#   0 on success, 1 when WEZTERM_PANE is unset/empty/non-numeric
_wez_resolve_self_pane() {
  local self="${WEZTERM_PANE:-}"
  if [[ -n "$self" ]] && [[ "$self" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "$self"
    return 0
  fi
  return 1
}

# Resolve the active pane within the same window as the "self" pane.
# Looks up self's window_id from `wezterm cli list --format json`, then returns
# the pane with is_active==true in that window. self must be resolvable first.
# Outputs:
#   stdout: numeric pane id on success
# Returns:
#   0 on success, 1 when self is unresolvable or no active pane is found
_wez_resolve_parent_window_pane() {
  local self_pane
  if ! self_pane=$(_wez_resolve_self_pane); then
    return 1
  fi

  local json
  if ! json=$(wezterm cli --no-auto-start list --format json 2>/dev/null); then
    return 1
  fi

  command -v jq >/dev/null 2>&1 || return 1

  # pane_id / window_id are compared as strings (tostring) to match whether
  # WezTerm emits them as JSON numbers or strings (same approach as
  # _wez_pane_exists). $win is required: if self's window_id is null/absent we
  # fail explicitly rather than matching panes whose window_id is also null.
  # D1 (known limit): if a window reports multiple is_active==true panes, the
  # first in JSON order wins (WezTerm normally has one active pane per window).
  local target
  target=$(jq -r --arg self "$self_pane" '
    (map(select((.pane_id | tostring) == $self)) | .[0].window_id) as $win
    | if ($win == null) then empty
      else
        map(select((.window_id | tostring) == ($win | tostring) and .is_active == true))
        | .[0].pane_id // empty
      end
  ' <<< "$json" 2>/dev/null) || return 1

  if [[ -n "$target" ]] && [[ "$target" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "$target"
    return 0
  fi
  return 1
}

# --- Subcommand: list ---

_wez_pane_list() {
  local opt_quiet=false
  local opt_verbose=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --quiet)   opt_quiet=true ;;
      --verbose) opt_verbose=true ;;
      --help|-h)
        cat <<'EOF'
Usage: wez pane list [options]

List all WezTerm panes as JSON.

Options:
  --quiet          Suppress status messages on stderr
  --verbose        Show pane count on stderr
  -h, --help       Show this help
EOF
        return 0
        ;;
      *)
        wez_error "pane list: unknown option: $1"
        return "${WEZ_EXIT_USAGE}"
        ;;
    esac
    shift
  done

  local json
  if ! json=$(wezterm cli --no-auto-start list --format json 2>/dev/null); then
    wez_error "pane list: failed to list panes"
    return "${WEZ_EXIT_PANE_OP_FAILED}"
  fi

  if [[ "$opt_verbose" == true ]] && [[ "$opt_quiet" != true ]]; then
    local count=0
    if command -v jq >/dev/null 2>&1; then
      count=$(jq 'length' <<< "$json" 2>/dev/null) || count=0
    else
      count=$(grep -o '"pane_id"' <<< "$json" 2>/dev/null | wc -l | tr -d '[:space:]') || count=0
    fi
    wez_info "pane list: ${count} panes"
  fi

  printf '%s\n' "$json"
}

# --- Subcommand: split ---

_wez_pane_split() {
  local opt_direction="--right"
  local opt_percent=""
  local opt_pane_id=""
  local opt_target=""
  local opt_json=false
  local opt_wait_ready=false
  local opt_timeout=10
  local opt_cwd=""
  # PROG passthrough (DJ-4 #210): everything after a literal `--` becomes the
  # program the new pane runs instead of the default shell. Passed verbatim to
  # `wezterm cli split-pane -- <PROG>...` (split-pane treats trailing args after
  # `--` as PROG per wezterm's official spec). Empty when no `--` is given, in
  # which case the behavior is fully backward-compatible (default shell split).
  local -a prog=()
  local have_prog=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --)
        # Consume the rest as PROG (do not re-parse as options).
        shift
        have_prog=true
        prog=("$@")
        break
        ;;
      --right)       opt_direction="--right" ;;
      --bottom)      opt_direction="--bottom" ;;
      --left)        opt_direction="--left" ;;
      --top)         opt_direction="--top" ;;
      --percent)
        if [[ -z "${2:-}" ]] || ! [[ "$2" =~ ^[1-9][0-9]?$|^100$ ]]; then
          wez_error "pane split: --percent requires an integer between 1 and 100"
          return "${WEZ_EXIT_USAGE}"
        fi
        opt_percent="$2"; shift
        ;;
      --pane-id)
        if [[ -z "${2:-}" ]]; then
          wez_error "pane split: --pane-id requires a value"
          return "${WEZ_EXIT_USAGE}"
        fi
        if ! [[ "$2" =~ ^[0-9]+$ ]]; then
          wez_error "pane split: --pane-id requires a numeric pane id"
          return "${WEZ_EXIT_USAGE}"
        fi
        opt_pane_id="$2"; shift
        ;;
      --target)
        if [[ -z "${2:-}" ]]; then
          wez_error "pane split: --target requires a value (self|parent-window|explicit)"
          return "${WEZ_EXIT_USAGE}"
        fi
        case "$2" in
          self|parent-window|explicit) opt_target="$2" ;;
          *)
            wez_error "pane split: --target must be one of: self, parent-window, explicit (got: $2)"
            return "${WEZ_EXIT_USAGE}"
            ;;
        esac
        shift
        ;;
      --cwd)
        if [[ -z "${2:-}" ]]; then
          wez_error "pane split: --cwd requires a path"
          return "${WEZ_EXIT_USAGE}"
        fi
        if [[ ! -d "$2" ]]; then
          wez_error "pane split: --cwd path does not exist: $2"
          return "${WEZ_EXIT_USAGE}"
        fi
        opt_cwd="$2"; shift
        ;;
      --json)        opt_json=true ;;
      --wait-ready)  opt_wait_ready=true ;;
      --timeout)
        if [[ -z "${2:-}" ]] || ! [[ "$2" =~ ^[1-9][0-9]*$ ]]; then
          wez_error "pane split: --timeout requires a positive integer (seconds)"
          return "${WEZ_EXIT_USAGE}"
        fi
        opt_timeout="$2"; shift
        ;;
      --help|-h)
        cat <<'EOF'
Usage: wez pane split [options] [-- PROG [ARGS...]]

Split the current (or specified) pane and create a new one.
Default direction: --right.

Options:
  --right          Split horizontally, new pane on the right (default)
  --bottom         Split vertically, new pane on the bottom
  --left           Split horizontally, new pane on the left
  --top            Split vertically, new pane on the top
  --percent <N>    Size of the new pane as percentage (default: 50)
  --pane-id <ID>   Specify the source pane to split (explicit target)
  --target <T>     Targeting mode: self | parent-window | explicit
                     self           Split the pane this command runs in
                                    (resolved from WEZTERM_PANE)
                     parent-window  Split the active pane in self's window
                     explicit       Split --pane-id (which becomes required)
                   Priority: explicit (--pane-id or --target explicit)
                             > self > parent-window.
                   Omitting both --target and --pane-id tries self and
                   falls back to wezterm's native default with a warning
                   (WEZTERM_PANE if set, else the active pane).
                   Note: parent-window requires jq.
  --cwd <PATH>     Set working directory for the new pane
  --json           Output result as JSON
  --wait-ready     Wait until the new pane is ready for input
  --timeout <SEC>  Timeout for --wait-ready in seconds (default: 10)
  -h, --help       Show this help

Trailing arguments after a literal `--` are forwarded verbatim as the
program (PROG) for the new pane, run instead of the default shell
(wezterm cli split-pane -- PROG ...). Without `--`, the new pane runs
the default shell (backward-compatible). Example:
  wez pane split --right --percent 40 --cwd "$dir" -- glow -p -- "$file"
EOF
        return 0
        ;;
      *)
        wez_error "pane split: unknown option: $1"
        return "${WEZ_EXIT_USAGE}"
        ;;
    esac
    shift
  done

  # --- Resolve the source pane to split (DJ-8 targeting) ---
  # Priority: explicit (--pane-id or --target explicit) > self > parent-window.
  # The resolved id (if any) is appended as --pane-id; an empty resolution lets
  # wezterm use its native default (WEZTERM_PANE if set, else the active pane).
  local resolved_pane_id="$opt_pane_id"

  if [[ "$opt_target" == "explicit" ]]; then
    if [[ -z "$opt_pane_id" ]]; then
      wez_error "pane split: --target explicit requires --pane-id"
      return "${WEZ_EXIT_USAGE}"
    fi
    # explicit + --pane-id: id already in resolved_pane_id.
  elif [[ -n "$opt_pane_id" ]]; then
    # Explicit --pane-id (no/compatible --target): highest priority, use as-is.
    resolved_pane_id="$opt_pane_id"
  elif [[ "$opt_target" == "self" ]]; then
    if ! resolved_pane_id=$(_wez_resolve_self_pane); then
      wez_error "pane split: --target self could not resolve WEZTERM_PANE"
      return "${WEZ_EXIT_PANE_NOT_FOUND}"
    fi
    # Explicit self: WEZTERM_PANE may be numeric but stale (pane gone). Verify
    # existence for consistency with send/capture, returning NOT_FOUND(3)
    # instead of letting the split fail later as OP_FAILED(5).
    if ! _wez_pane_exists "$resolved_pane_id"; then
      wez_error "pane split: --target self pane ${resolved_pane_id} not found"
      return "${WEZ_EXIT_PANE_NOT_FOUND}"
    fi
  elif [[ "$opt_target" == "parent-window" ]]; then
    # parent-window needs jq to query window_id / is_active from the list JSON.
    # Detect jq absence first so the failure is a clear dependency error
    # (OP_FAILED) rather than an opaque "pane not found". self (WEZTERM_PANE
    # only) and the B3 default do not need jq and are unaffected.
    if ! command -v jq >/dev/null 2>&1; then
      wez_error "pane split: --target parent-window requires jq (not installed); install jq or use --target self / --pane-id"
      return "${WEZ_EXIT_PANE_OP_FAILED}"
    fi
    if ! resolved_pane_id=$(_wez_resolve_parent_window_pane); then
      wez_error "pane split: --target parent-window could not resolve the active pane (WEZTERM_PANE unset or window lookup failed)"
      return "${WEZ_EXIT_PANE_NOT_FOUND}"
    fi
  else
    # B3 default: no --target, no --pane-id. Try self; on failure omit --pane-id
    # and let wezterm use its native default (WEZTERM_PANE if set, else active).
    if ! resolved_pane_id=$(_wez_resolve_self_pane); then
      wez_warn "pane split: WEZTERM_PANE unresolved; falling back to wezterm native default (WEZTERM_PANE if set, else active pane)"
      resolved_pane_id=""
    fi
  fi

  local -a split_args=("$opt_direction")
  [[ -n "$opt_percent" ]] && split_args+=(--percent "$opt_percent")
  [[ -n "$resolved_pane_id" ]] && split_args+=(--pane-id "$resolved_pane_id")
  [[ -n "$opt_cwd" ]] && split_args+=(--cwd "$opt_cwd")
  # PROG passthrough (DJ-4 #210): append `-- <PROG>...` last so the new pane
  # runs PROG instead of the default shell. `have_prog` (not array length)
  # gates this so a bare trailing `--` still forwards an (empty) PROG marker if
  # ever given; in practice PROG is non-empty (e.g. glow -p -- <path>).
  if [[ "$have_prog" == true ]]; then
    split_args+=(-- "${prog[@]+"${prog[@]}"}")
  fi

  local new_pane_id
  if ! new_pane_id=$(wezterm cli --no-auto-start split-pane "${split_args[@]}" 2>/dev/null); then
    wez_error "pane split: failed to split pane"
    return "${WEZ_EXIT_PANE_OP_FAILED}"
  fi
  if ! [[ "$new_pane_id" =~ ^[0-9]+$ ]]; then
    wez_error "pane split: unexpected pane id from wezterm: ${new_pane_id}"
    return "${WEZ_EXIT_PANE_OP_FAILED}"
  fi

  if [[ "$opt_wait_ready" == true ]]; then
    if ! _wez_wait_pane_ready "$new_pane_id" "$opt_timeout"; then
      wez_warn "pane split: timed out waiting for pane ${new_pane_id} to become ready"
      if [[ "$opt_json" == true ]]; then
        _wez_pane_split_json "$new_pane_id" "timeout"
      else
        printf '%s\n' "$new_pane_id"
      fi
      return "${WEZ_EXIT_TIMEOUT}"
    fi
  fi

  if [[ "$opt_json" == true ]]; then
    _wez_pane_split_json "$new_pane_id" "ok"
  else
    printf '%s\n' "$new_pane_id"
  fi
}

_wez_pane_split_json() {
  local pane_id="$1"
  local status="$2"
  if command -v jq >/dev/null 2>&1; then
    jq -n --arg pane_id "$pane_id" --arg status "$status" \
      '{"pane_id": ($pane_id | tonumber), "status": $status}'
  else
    printf '{"pane_id":%s,"status":"%s"}\n' "$pane_id" "$status"
  fi
}

# Polling: wait until pane output is non-empty and stable.
# Non-empty: [[ "$curr" == *[!$' \t\n']* ]]
# Stable: last 5 lines unchanged across 2 consecutive checks.
# Interval: 0.5s. Timeout: configurable (default 10s).
# Uses integer milliseconds to avoid bc dependency.
_wez_wait_pane_ready() {
  local pane_id="$1"
  local timeout="${2:-10}"
  local interval_ms=500
  local timeout_ms=$((timeout * 1000))
  local elapsed_ms=0
  local prev_tail=""

  while (( elapsed_ms < timeout_ms )); do
    local curr
    curr=$(wezterm cli --no-auto-start get-text --pane-id "$pane_id" 2>/dev/null) || true

    if [[ "$curr" == *[!$' \t\n']* ]]; then
      local curr_tail
      curr_tail=$(tail -n 5 <<< "$curr")
      if [[ -n "$prev_tail" ]] && [[ "$curr_tail" == "$prev_tail" ]]; then
        return 0
      fi
      prev_tail="$curr_tail"
    fi

    sleep 0.5
    elapsed_ms=$((elapsed_ms + interval_ms))
  done

  return 1
}

# --- Subcommand: send ---

_wez_pane_send() {
  local opt_pane_id=""
  local opt_json=false
  local text=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --pane-id)
        if [[ -z "${2:-}" ]]; then
          wez_error "pane send: --pane-id requires a value"
          return "${WEZ_EXIT_USAGE}"
        fi
        opt_pane_id="$2"; shift
        ;;
      --json)  opt_json=true ;;
      --help|-h)
        cat <<'EOF'
Usage: wez pane send (<pane-id> | --pane-id <ID>) <text>

Send text to a pane as if typed, then press Enter. Uses --no-paste mode.
Newline and carriage-return characters in text are rejected; the command
appends its own trailing newline when sending.

Options:
  --pane-id <ID>   Target pane (alternative to positional argument)
  --json           Output result as JSON
  -h, --help       Show this help
EOF
        return 0
        ;;
      -*)
        wez_error "pane send: unknown option: $1"
        return "${WEZ_EXIT_USAGE}"
        ;;
      *)
        if [[ -z "$opt_pane_id" ]]; then
          opt_pane_id="$1"
        elif [[ -z "$text" ]]; then
          text="$1"
        else
          wez_error "pane send: too many arguments"
          return "${WEZ_EXIT_USAGE}"
        fi
        ;;
    esac
    shift
  done

  if [[ -z "$opt_pane_id" ]]; then
    wez_error "pane send: pane-id is required"
    return "${WEZ_EXIT_USAGE}"
  fi
  if ! [[ "$opt_pane_id" =~ ^[0-9]+$ ]]; then
    wez_error "pane send: invalid pane-id: $opt_pane_id"
    return "${WEZ_EXIT_USAGE}"
  fi
  if [[ -z "$text" ]]; then
    wez_error "pane send: text is required"
    return "${WEZ_EXIT_USAGE}"
  fi

  # Reject newlines and carriage returns
  if [[ "$text" == *$'\n'* ]] || [[ "$text" == *$'\r'* ]]; then
    wez_error "pane send: text must not contain newlines or carriage returns"
    return "${WEZ_EXIT_USAGE}"
  fi

  if ! printf '%s\n' "$text" | wezterm cli --no-auto-start send-text --pane-id "$opt_pane_id" --no-paste 2>/dev/null; then
    if ! _wez_pane_exists "$opt_pane_id"; then
      wez_error "pane send: pane ${opt_pane_id} not found"
      return "${WEZ_EXIT_PANE_NOT_FOUND}"
    fi
    wez_error "pane send: failed to send text to pane ${opt_pane_id}"
    return "${WEZ_EXIT_PANE_OP_FAILED}"
  fi

  if [[ "$opt_json" == true ]]; then
    if command -v jq >/dev/null 2>&1; then
      jq -n --arg pane_id "$opt_pane_id" '{"pane_id": ($pane_id | tonumber), "status": "sent"}'
    else
      printf '{"pane_id":%s,"status":"sent"}\n' "$opt_pane_id"
    fi
  fi
}

# --- Subcommand: capture ---

_wez_pane_capture() {
  local opt_pane_id=""
  local opt_lines=""
  local opt_raw=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --pane-id)
        if [[ -z "${2:-}" ]]; then
          wez_error "pane capture: --pane-id requires a value"
          return "${WEZ_EXIT_USAGE}"
        fi
        opt_pane_id="$2"; shift
        ;;
      --lines)
        if [[ -z "${2:-}" ]] || ! [[ "$2" =~ ^[1-9][0-9]*$ ]]; then
          wez_error "pane capture: --lines requires a positive integer"
          return "${WEZ_EXIT_USAGE}"
        fi
        opt_lines="$2"; shift
        ;;
      --raw) opt_raw=true ;;
      --help|-h)
        cat <<'EOF'
Usage: wez pane capture (<pane-id> | --pane-id <ID>) [options]

Capture text output from a pane.
Default: returns plain text with trailing blank lines stripped.

Options:
  --pane-id <ID>   Target pane (alternative to positional argument)
  --lines <N>      Capture only the last N lines
  --raw            Include ANSI escape sequences (uses get-text --escapes)
  -h, --help       Show this help
EOF
        return 0
        ;;
      -*)
        wez_error "pane capture: unknown option: $1"
        return "${WEZ_EXIT_USAGE}"
        ;;
      *)
        if [[ -z "$opt_pane_id" ]]; then
          opt_pane_id="$1"
        else
          wez_error "pane capture: too many arguments"
          return "${WEZ_EXIT_USAGE}"
        fi
        ;;
    esac
    shift
  done

  if [[ -z "$opt_pane_id" ]]; then
    wez_error "pane capture: pane-id is required"
    return "${WEZ_EXIT_USAGE}"
  fi
  if ! [[ "$opt_pane_id" =~ ^[0-9]+$ ]]; then
    wez_error "pane capture: invalid pane-id: $opt_pane_id"
    return "${WEZ_EXIT_USAGE}"
  fi

  local -a get_args=(--pane-id "$opt_pane_id")
  [[ "$opt_raw" == true ]] && get_args+=(--escapes)

  local output
  if ! output=$(wezterm cli --no-auto-start get-text "${get_args[@]}" 2>/dev/null); then
    if ! _wez_pane_exists "$opt_pane_id"; then
      wez_error "pane capture: pane ${opt_pane_id} not found"
      return "${WEZ_EXIT_PANE_NOT_FOUND}"
    fi
    wez_error "pane capture: failed to capture from pane ${opt_pane_id}"
    return "${WEZ_EXIT_PANE_OP_FAILED}"
  fi

  if [[ "$opt_raw" != true ]]; then
    output=$(printf '%s\n' "$output" | _wez_strip_trailing_blank)
  fi

  if [[ -n "$opt_lines" ]]; then
    printf '%s\n' "$output" | tail -n "$opt_lines"
  else
    printf '%s\n' "$output"
  fi
}

# --- Subcommand: kill ---

_wez_pane_kill() {
  local opt_pane_id=""
  local opt_json=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --pane-id)
        if [[ -z "${2:-}" ]]; then
          wez_error "pane kill: --pane-id requires a value"
          return "${WEZ_EXIT_USAGE}"
        fi
        opt_pane_id="$2"; shift
        ;;
      --json)  opt_json=true ;;
      --help|-h)
        cat <<'EOF'
Usage: wez pane kill (<pane-id> | --pane-id <ID>) [options]

Kill (close) a pane. No confirmation prompt.

Options:
  --pane-id <ID>   Target pane (alternative to positional argument)
  --json           Output result as JSON
  -h, --help       Show this help
EOF
        return 0
        ;;
      -*)
        wez_error "pane kill: unknown option: $1"
        return "${WEZ_EXIT_USAGE}"
        ;;
      *)
        if [[ -z "$opt_pane_id" ]]; then
          opt_pane_id="$1"
        else
          wez_error "pane kill: too many arguments"
          return "${WEZ_EXIT_USAGE}"
        fi
        ;;
    esac
    shift
  done

  if [[ -z "$opt_pane_id" ]]; then
    wez_error "pane kill: pane-id is required"
    return "${WEZ_EXIT_USAGE}"
  fi
  if ! [[ "$opt_pane_id" =~ ^[0-9]+$ ]]; then
    wez_error "pane kill: invalid pane-id: $opt_pane_id"
    return "${WEZ_EXIT_USAGE}"
  fi

  if ! wezterm cli --no-auto-start kill-pane --pane-id "$opt_pane_id" 2>/dev/null; then
    if ! _wez_pane_exists "$opt_pane_id"; then
      wez_error "pane kill: pane ${opt_pane_id} not found"
      return "${WEZ_EXIT_PANE_NOT_FOUND}"
    fi
    wez_error "pane kill: failed to kill pane ${opt_pane_id}"
    return "${WEZ_EXIT_PANE_OP_FAILED}"
  fi

  if [[ "$opt_json" == true ]]; then
    if command -v jq >/dev/null 2>&1; then
      jq -n --arg pane_id "$opt_pane_id" '{"pane_id": ($pane_id | tonumber), "status": "killed"}'
    else
      printf '{"pane_id":%s,"status":"killed"}\n' "$opt_pane_id"
    fi
  fi
}

# --- Subcommand: activate ---

_wez_pane_activate() {
  local opt_pane_id=""
  local opt_json=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --pane-id)
        if [[ -z "${2:-}" ]]; then
          wez_error "pane activate: --pane-id requires a value"
          return "${WEZ_EXIT_USAGE}"
        fi
        opt_pane_id="$2"; shift
        ;;
      --json)  opt_json=true ;;
      --help|-h)
        cat <<'EOF'
Usage: wez pane activate (<pane-id> | --pane-id <ID>) [options]

Activate (focus) a pane. Useful after 'split' to restore focus to the
source pane, e.g.: wez pane split; wez pane activate <source-id>.

Provide the target as the positional argument or via --pane-id.
On success nothing is printed unless --json is given.

Options:
  --pane-id <ID>   Target pane (alternative to positional argument)
  --json           Output result as JSON
  -h, --help       Show this help
EOF
        return 0
        ;;
      -*)
        wez_error "pane activate: unknown option: $1"
        return "${WEZ_EXIT_USAGE}"
        ;;
      *)
        if [[ -z "$opt_pane_id" ]]; then
          opt_pane_id="$1"
        else
          wez_error "pane activate: too many arguments"
          return "${WEZ_EXIT_USAGE}"
        fi
        ;;
    esac
    shift
  done

  if [[ -z "$opt_pane_id" ]]; then
    wez_error "pane activate: pane-id is required"
    return "${WEZ_EXIT_USAGE}"
  fi
  if ! [[ "$opt_pane_id" =~ ^[0-9]+$ ]]; then
    wez_error "pane activate: invalid pane-id: $opt_pane_id"
    return "${WEZ_EXIT_USAGE}"
  fi

  if ! wezterm cli --no-auto-start activate-pane --pane-id "$opt_pane_id" 2>/dev/null; then
    if ! _wez_pane_exists "$opt_pane_id"; then
      wez_error "pane activate: pane ${opt_pane_id} not found"
      return "${WEZ_EXIT_PANE_NOT_FOUND}"
    fi
    wez_error "pane activate: failed to activate pane ${opt_pane_id}"
    return "${WEZ_EXIT_PANE_OP_FAILED}"
  fi

  if [[ "$opt_json" == true ]]; then
    if command -v jq >/dev/null 2>&1; then
      jq -n --arg pane_id "$opt_pane_id" '{"pane_id": ($pane_id | tonumber), "status": "activated"}'
    else
      printf '{"pane_id":%s,"status":"activated"}\n' "$opt_pane_id"
    fi
  fi
}

# --- Dispatcher ---

_wez_pane_help() {
  cat <<'EOF'
Usage: wez pane [--socket <path>] <subcommand> [options]

Manage WezTerm panes.

Subcommands:
  list      List all panes as JSON
  split     Split a pane to create a new one
  send      Send text to a pane
  capture   Capture text output from a pane
  kill      Kill (close) a pane
  activate  Activate (focus) a pane

Options (before subcommand):
  --socket <path>  Use specific socket path (skip auto-detection)

Run 'wez pane <subcommand> --help' for more information.

Exit codes:
  0    Success
  1    Socket not found
  2    Connection failed
  3    Pane not found
  4    Timeout (--wait-ready)
  5    Pane operation failed
  64   Usage error
  127  wezterm not installed
EOF
}

# Two-stage parsing:
# Stage 1: Extract --socket and subcommand (--socket must precede subcommand)
# Stage 2: Forward remaining args to subcommand handler
wez_cmd_pane() {
  local opt_socket=""
  local subcmd=""
  local -a subcmd_args=()

  # Stage 1: parse --socket and extract subcommand
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --socket)
        if [[ -z "${2:-}" ]]; then
          wez_error "pane: --socket requires a path argument"
          return "${WEZ_EXIT_USAGE}"
        fi
        opt_socket="$2"
        shift
        ;;
      --help|-h|help)
        _wez_pane_help
        return 0
        ;;
      -*)
        wez_error "pane: unknown option: $1 (options must precede subcommand)"
        return "${WEZ_EXIT_USAGE}"
        ;;
      *)
        subcmd="$1"
        shift
        if [[ $# -gt 0 ]]; then
          subcmd_args=("$@")
        fi
        break
        ;;
    esac
    shift
  done

  if [[ -z "$subcmd" ]]; then
    _wez_pane_help
    return 0
  fi

  # Socket discovery and export
  local socket exit_code=0
  socket=$(wez_discover_socket "$opt_socket") || exit_code=$?
  if [[ $exit_code -ne 0 ]]; then
    _wez_warn_stale_env_socket "pane: " "$opt_socket" ""
    case $exit_code in
      "${WEZ_EXIT_NO_WEZTERM}")
        wez_error "pane: wezterm is not installed"
        ;;
      "${WEZ_EXIT_NOT_FOUND}")
        if [[ -n "$opt_socket" ]]; then
          wez_error "pane: specified socket not found: ${opt_socket}"
        else
          wez_error "pane: no WezTerm socket found"
        fi
        ;;
      "${WEZ_EXIT_CONN_FAIL}")
        wez_error "pane: socket connection failed"
        ;;
    esac
    return "$exit_code"
  fi

  if ! wez_verify_connection "$socket" >/dev/null; then
    _wez_warn_stale_env_socket "pane: " "$opt_socket" ""
    wez_error "pane: socket connection failed"
    return "${WEZ_EXIT_CONN_FAIL}"
  fi

  local pane_op=""
  case "$subcmd" in
    split|send|capture|kill|activate) pane_op="pane ${subcmd}" ;;
  esac
  _wez_use_socket "pane" "$opt_socket" "$socket" "$pane_op" || return $?

  # Stage 2: dispatch to subcommand
  case "$subcmd" in
    list)     _wez_pane_list "${subcmd_args[@]+"${subcmd_args[@]}"}" ;;
    split)    _wez_pane_split "${subcmd_args[@]+"${subcmd_args[@]}"}" ;;
    send)     _wez_pane_send "${subcmd_args[@]+"${subcmd_args[@]}"}" ;;
    capture)  _wez_pane_capture "${subcmd_args[@]+"${subcmd_args[@]}"}" ;;
    kill)     _wez_pane_kill "${subcmd_args[@]+"${subcmd_args[@]}"}" ;;
    activate) _wez_pane_activate "${subcmd_args[@]+"${subcmd_args[@]}"}" ;;
    *)
      wez_error "pane: unknown subcommand: ${subcmd}"
      printf '%s\n' "Run 'wez pane --help' for usage information." >&2
      return "${WEZ_EXIT_USAGE}"
      ;;
  esac
}
