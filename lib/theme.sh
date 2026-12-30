# shellcheck shell=bash
# Color themes.
# Part of gh-runner-status; sourced, not run.

# Theme palette. Override with GH_RUNNER_STATUS_THEME=light|dark|neon
# (default: dark). Each theme is a set of ANSI color escapes the
# renderers consume — keeps color choices in one place.
_theme_init() {
  local theme="${GH_RUNNER_STATUS_THEME:-dark}"
  case "$theme" in
    light)
      # Lighter terminals: avoid dim-grey on white bg (unreadable).
      # Use bold + standard colors with darker accents.
      THEME_BANNER=$'\033[1;34m'      # bold blue
      THEME_BANNER_META=$'\033[34m'   # blue
      THEME_PROMPT=$'\033[1;35m'      # bold magenta
      THEME_HOTKEY=$'\033[1;33m'      # bold yellow
      THEME_HOTKEY_LBL=$'\033[33m'    # yellow
      THEME_OK=$'\033[1;32m'          # bold green
      THEME_WARN=$'\033[1;33m'        # bold yellow
      THEME_ERR=$'\033[1;31m'         # bold red
      THEME_DIM=$'\033[2;90m'         # dim grey (subtle)
      THEME_RULE=$'\033[34m'          # blue
      THEME_RESET=$'\033[0m'
      ;;
    neon)
      # High-contrast popping colors. Looks great on a dark bg.
      THEME_BANNER=$'\033[1;38;5;201m'   # hot pink
      THEME_BANNER_META=$'\033[38;5;213m' # lighter pink
      THEME_PROMPT=$'\033[1;38;5;51m'    # bright cyan
      THEME_HOTKEY=$'\033[1;38;5;226m'   # bright yellow
      THEME_HOTKEY_LBL=$'\033[38;5;220m' # gold
      THEME_OK=$'\033[1;38;5;46m'        # vivid green
      THEME_WARN=$'\033[1;38;5;214m'     # orange
      THEME_ERR=$'\033[1;38;5;196m'      # vivid red
      THEME_DIM=$'\033[38;5;240m'        # mid grey
      THEME_RULE=$'\033[38;5;141m'       # purple
      THEME_RESET=$'\033[0m'
      ;;
    dark|*)
      # Default: dark terminal, bright text. Still pops without being
      # garish. Bright variants of the standard 8 colors.
      THEME_BANNER=$'\033[1;96m'         # bright cyan, bold
      THEME_BANNER_META=$'\033[96m'      # bright cyan
      THEME_PROMPT=$'\033[1;96m'         # bright cyan, bold
      THEME_HOTKEY=$'\033[1;93m'         # bright yellow, bold
      THEME_HOTKEY_LBL=$'\033[37m'       # white
      THEME_OK=$'\033[1;92m'             # bright green
      THEME_WARN=$'\033[1;93m'           # bright yellow
      THEME_ERR=$'\033[1;91m'            # bright red
      THEME_DIM=$'\033[2;37m'            # dim grey
      THEME_RULE=$'\033[2;36m'           # dim cyan
      THEME_RESET=$'\033[0m'
      ;;
  esac
}

# Initialize once on script load so the env-var check happens early.
_theme_init
