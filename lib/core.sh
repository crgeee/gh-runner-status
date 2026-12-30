# shellcheck shell=bash
# Settings, debug log, terminal state, config files and input checks.
# Part of gh-runner-status; sourced, not run.

# Bash 4+ supports fractional `read -t` timeouts and a few other
# niceties (mapfile, namerefs, `${var^^}`). macOS still ships /bin/bash
# 3.2 by default — Apple froze it pre-GPLv3. Capture once so the rest
# of the script can branch cheaply without re-checking BASH_VERSINFO.
if (( ${BASH_VERSINFO[0]:-0} >= 4 )); then
  BASH_HAS_FRACTIONAL_TIMEOUT=1
else
  BASH_HAS_FRACTIONAL_TIMEOUT=0
fi

# Debug log. Enable with GH_RUNNER_STATUS_DEBUG=1 to capture
# dashboard events (key presses, EOF, refreshes, quit transitions)
# to $XDG_STATE_HOME/gh-runner-status/debug.log. Capped at 1MB —
# when full we rotate to debug.log.1 and start fresh, so a
# long-running dashboard can't fill the disk.
DEBUG_LOG_ENABLED="${GH_RUNNER_STATUS_DEBUG:-0}"
DEBUG_LOG_PATH=""
DEBUG_LOG_MAX_BYTES="${GH_RUNNER_STATUS_DEBUG_MAX_BYTES:-1048576}"
if [[ "$DEBUG_LOG_ENABLED" == "1" ]]; then
  _debug_dir="${XDG_STATE_HOME:-$HOME/.local/state}/gh-runner-status"
  if mkdir -p "$_debug_dir" 2>/dev/null; then
    DEBUG_LOG_PATH="$_debug_dir/debug.log"
  fi
fi

dlog() {
  [[ "$DEBUG_LOG_ENABLED" == "1" && -n "$DEBUG_LOG_PATH" ]] || return 0
  # Rotate if oversized. Cheap stat; only on every call and only
  # noticeable at startup of a fresh dashboard. Keep one rotation
  # generation (debug.log → debug.log.1).
  if [[ -f "$DEBUG_LOG_PATH" ]]; then
    local sz
    sz=$(stat -c %s "$DEBUG_LOG_PATH" 2>/dev/null || stat -f %z "$DEBUG_LOG_PATH" 2>/dev/null || echo 0)
    if (( sz > DEBUG_LOG_MAX_BYTES )); then
      mv -f "$DEBUG_LOG_PATH" "${DEBUG_LOG_PATH}.1" 2>/dev/null || true
    fi
  fi
  printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*" >>"$DEBUG_LOG_PATH" 2>/dev/null || true
}

# User settings file. Persists theme + future preferences across
# invocations so the user doesn't have to put env vars in .bashrc.
# Env vars still win over the file (so `GH_RUNNER_STATUS_THEME=neon
# gh runner-status` always works).
_settings_path() {
  echo "${XDG_CONFIG_HOME:-$HOME/.config}/gh-runner-status/settings"
}

_load_settings() {
  local cfg
  cfg=$(_settings_path)
  [[ -f "$cfg" ]] || return 0
  # Parse safely: only known keys, no shell sourcing. Validate values
  # against an allowlist so a malformed file (or CRLF from a Windows
  # editor) can't pollute the environment.
  while IFS='=' read -r key value; do
    key="${key#"${key%%[![:space:]]*}"}"
    key="${key%"${key##*[![:space:]]}"}"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    value="${value%$'\r'}"  # tolerate CRLF
    case "$key" in
      theme)
        # Only accept the known themes; unknown values are dropped
        # (a leftover dashboard would render with the dark fallback).
        case "$value" in
          dark|light|neon)
            [[ -z "${GH_RUNNER_STATUS_THEME:-}" ]] && export GH_RUNNER_STATUS_THEME="$value"
            ;;
        esac
        ;;
      ""|\#*) ;;
    esac
  done < <(grep -E '^(theme|#)' "$cfg" 2>/dev/null || true)
}

_save_setting() {
  local key="$1" value="$2"
  local cfg
  cfg=$(_settings_path)
  mkdir -p "$(dirname "$cfg")" || return 1
  local tmp
  tmp=$(mktemp "${cfg}.XXXXXX") || return 1
  if [[ -f "$cfg" ]]; then
    grep -v "^${key}=" "$cfg" >"$tmp" 2>/dev/null || true
  fi
  if ! printf '%s=%s\n' "$key" "$value" >>"$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  mv -f "$tmp" "$cfg" || { rm -f "$tmp"; return 1; }
}

# Initialize settings + theme. Skip when source-loaded by tests
# (NO_MAIN) so the bats suite doesn't pull in the developer's real
# ~/.config and break hermeticity.
if [[ -z "${GH_RUNNER_STATUS_NO_MAIN:-}" ]]; then
  _load_settings
fi

# Read up to 2 bytes with a short timeout into the named variable.
# Used to peek for follow-up bytes after reading `\e` so we can
# distinguish lone Esc from escape-sequence prefixes (arrow keys, etc.).
# Cross-version: 50ms on bash 4+, non-blocking peek on bash 3.2.
_read_short_peek() {
  if (( $# != 1 )); then
    echo "_read_short_peek: expected exactly one variable name (got $#)" >&2
    return 2
  fi
  local __varname="$1"
  if [[ ! "$__varname" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    echo "_read_short_peek: '$__varname' is not a valid bash identifier" >&2
    return 2
  fi
  # shellcheck disable=SC2229 # intentional indirection: bash `read` reads into the variable named by $__varname
  if [[ "$BASH_HAS_FRACTIONAL_TIMEOUT" == "1" ]]; then
    read -rsn 2 -t 0.05 "$__varname" 2>/dev/null  # bash4-ok: gated by BASH_HAS_FRACTIONAL_TIMEOUT
  else
    # 3.2's `-t 0` returns without reading, which left arrow-key bytes
    # to be taken as separate key presses. Arrows arrive whole, so this
    # returns at once for them; only a lone Esc waits out the second.
    read -rsn 2 -t 1 "$__varname" 2>/dev/null
  fi
}

# Dashboard screen mode: hidden cursor, and no auto-wrap so an over-wide
# row is cropped instead of breaking in-place redraws.
SCREEN_ACTIVE=0
_screen_enter() {
  [[ -t 1 && $SCREEN_ACTIVE -eq 0 ]] || return 0
  SCREEN_ACTIVE=1
  printf '\033[?25l\033[?7l'
}
_screen_leave() {
  [[ $SCREEN_ACTIVE -eq 1 ]] || return 0
  SCREEN_ACTIVE=0
  printf '\033[?25h\033[?7h'
}

tmpdir=""
_on_exit() {
  _screen_leave
  rm -rf "${tmpdir:-}" "${DASHBOARD_DIR:-}"
}
trap _on_exit EXIT

require() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "error: '$1' is required but not installed" >&2
    exit 2
  }
}

# Reject anything that doesn't look like "owner/repo" — keeps us from
# building URLs like `repos/../../user/...` or accepting `?` / `#` in
# the path. GitHub itself only allows [A-Za-z0-9._-] in owner and repo
# names, so this is the canonical shape.
validate_repo() {
  local repo="$1"
  # `.` and `..` are path steps, not names.
  if [[ ! "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ || "/$repo/" == */./* || "/$repo/" == */../* ]]; then
    echo "error: invalid repo (expected owner/name, got: $repo)" >&2
    return 1
  fi
}

# Block runner names that could be reparsed as flags by launchctl/
# systemctl/tail (e.g. "--no-block", "default.target"). The GitHub
# installer always names runners actions.runner.<owner>-<repo>.<runner>.
validate_runner_name() {
  local name="$1"
  # Match `actions.runner.<owner>-<repo>.<runner>` exactly. Two segments
  # after the prefix, neither may start with `-` (which would make the
  # name reparse as a flag by launchctl/systemctl/tail).
  if [[ ! "$name" =~ ^actions\.runner\.[A-Za-z0-9_][A-Za-z0-9_.-]*\.[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]]; then
    echo "error: invalid runner name (expected actions.runner.OWNER-REPO.NAME, got: $name)" >&2
    return 1
  fi
}

config_dir() {
  echo "${XDG_CONFIG_HOME:-$HOME/.config}/gh-runner-status"
}

config_path() {
  echo "$(config_dir)/repos"
}

read_config() {
  local file="$1"
  if [[ ! -f "$file" ]]; then
    echo "error: config file not found: $file" >&2
    echo "create it with one 'owner/repo' per line, or pass repos as arguments" >&2
    return 1
  fi
  sed 's/#.*//' "$file" | awk 'NF > 0 { print $1 }'
}

# Variant that returns 0 with empty output when the file is missing,
# so callers (REPL dashboard, stats) can decide how to surface "no
# config yet" without the harder exit-1 contract.
read_config_optional() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  sed 's/#.*//' "$file" | awk 'NF > 0 { print $1 }'
}

# Source $XDG_CONFIG_HOME/gh-runner-status/telegram if it exists,
# unless the env vars are already set.
load_telegram_config() {
  local cfg
  cfg="$(config_dir)/telegram"
  if [[ -z "${TELEGRAM_BOT_TOKEN:-}" || -z "${TELEGRAM_CHAT_ID:-}" ]]; then
    if [[ -f "$cfg" ]]; then
      # Read KEY=VALUE pairs without sourcing arbitrary shell — `source`
      # would let a malicious config run code (mkdir, curl, anything).
      # Only accept TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID, exact form.
      while IFS='=' read -r key value; do
        # Strip surrounding quotes and whitespace
        key="${key#"${key%%[![:space:]]*}"}"
        key="${key%"${key##*[![:space:]]}"}"
        value="${value#"${value%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"
        value="${value#\"}"; value="${value%\"}"
        value="${value#\'}"; value="${value%\'}"
        value="${value%$'\r'}"  # tolerate Windows-edited config
        case "$key" in
          TELEGRAM_BOT_TOKEN)
            [[ -z "${TELEGRAM_BOT_TOKEN:-}" ]] && export TELEGRAM_BOT_TOKEN="$value"
            ;;
          TELEGRAM_CHAT_ID)
            [[ -z "${TELEGRAM_CHAT_ID:-}" ]] && export TELEGRAM_CHAT_ID="$value"
            ;;
          ""|\#*) ;; # skip comments / blanks
        esac
      done < <(grep -E '^(TELEGRAM_(BOT_TOKEN|CHAT_ID)|#)' "$cfg" 2>/dev/null || true)
    fi
  fi
}
