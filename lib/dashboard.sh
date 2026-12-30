# shellcheck shell=bash
# The live dashboard.
# Part of gh-runner-status; sourced, not run.

render_repl_banner() {
  local has_color="$1"
  local short_host
  short_host=${HOSTNAME%%.*}
  [[ -z "$short_host" ]] && short_host=$(hostname 2>/dev/null || echo "")
  local now
  now=$(date '+%H:%M:%S')
  if [[ $has_color -eq 1 ]]; then
    printf '%s▸ gh-runner-status%s %sv%s%s %s•%s %s%s%s %s•%s %s%s%s\n' \
      "$THEME_BANNER" "$THEME_RESET" \
      "$THEME_BANNER_META" "$VERSION" "$THEME_RESET" \
      "$THEME_DIM" "$THEME_RESET" \
      "$THEME_BANNER_META" "${short_host:-localhost}" "$THEME_RESET" \
      "$THEME_DIM" "$THEME_RESET" \
      "$THEME_BANNER_META" "$now" "$THEME_RESET"
  else
    printf 'gh-runner-status v%s • %s • %s\n' "$VERSION" "${short_host:-localhost}" "$now"
  fi
  if [[ -n "${DASHBOARD_NEW_VERSION:-}" ]]; then
    printf '  %sv%s is out: press v to update%s\n' \
      "${THEME_WARN:-}" "$DASHBOARD_NEW_VERSION" "${THEME_RESET:-}"
  fi
}

render_repl_footer() {
  local has_color="$1"
  local refresh="${2:-30}"
  local keys="[↑↓] select  [i]nfo [s]tart [x] stop [l]ogs [d]elete [g] update  •  [u]sed [r]efresh [c]ommand [a]dd [t]heme [h]elp [q]uit"
  if [[ $has_color -eq 1 ]]; then
    printf '%s─%s ' "$THEME_RULE" "$THEME_RESET"
    printf '%s' "$keys" | awk -v k="$THEME_HOTKEY" -v l="$THEME_HOTKEY_LBL" -v r="$THEME_RESET" '
      { gsub(/\[[^]]*\]/, r k "&" r l); printf "%s%s%s\n", l, $0, r }'
  else
    printf -- '- %s\n' "$keys"
  fi
}

# Render the active dashboard: banner, status table, footer. Used on
# REPL entry and on /clear so the user always has live state visible
# rather than a blank prompt.
# Pull the current rows once and stash them in DASHBOARD_ROWS_CACHE,
# along with DASHBOARD_CACHE_STATUS so the renderer can distinguish:
#   ok           — rows ready to display (may be empty if no runners)
#   no_config    — config file missing or empty
#   fetch_error  — fetch attempted but failed (bad token, network down)
# Called by the dashboard loop on first paint, on timer expiry, and on
# explicit [r]efresh. Post-command redraws use the cache (no API call)
# so they're instant.
_dashboard_refresh_cache() {
  local cfg="${CONFIG_FILE:-$(config_path)}"
  DASHBOARD_CACHE_AT=$SECONDS
  if [[ ! -f "$cfg" || ! -s "$cfg" ]]; then
    DASHBOARD_ROWS_CACHE=""
    DASHBOARD_CACHE_STATUS="no_config"
    return 0
  fi
  local repos=()
  while IFS= read -r r; do
    [[ -n "$r" ]] && repos+=("$r")
  done < <(read_config_optional "$cfg")
  if [[ ${#repos[@]} -eq 0 ]]; then
    DASHBOARD_ROWS_CACHE=""
    DASHBOARD_CACHE_STATUS="no_config"
    return 0
  fi
  DASHBOARD_QUEUED=$(count_queued_runs "${repos[@]}")
  if DASHBOARD_ROWS_CACHE=$(collect_base_rows "${repos[@]}" 2>/dev/null); then
    DASHBOARD_CACHE_STATUS="ok"
  else
    DASHBOARD_ROWS_CACHE=""
    DASHBOARD_CACHE_STATUS="fetch_error"
  fi
}

# Workflow runs waiting to start, summed across repos.
count_queued_runs() {
  local repo n total=0
  for repo in "$@"; do
    n=$(gh api "repos/${repo}/actions/runs?status=queued&per_page=1" 2>/dev/null \
      | jq -r '.total_count // 0' 2>/dev/null || true)
    [[ "$n" =~ ^[0-9]+$ ]] && total=$(( total + n ))
  done
  echo "$total"
}

# One jq pass over the live rows prints:
#   line 1   total CPU% of runners on this machine (feeds the trend)
#   line 2   summary: counts, waiting runs, local load
#   line 3+  repo<TAB>name<TAB>local<TAB>busy<TAB>host, in display order
# Args: age, CPU history (space-separated), waiting runs, stale flag.
_dashboard_digest() {
  jq -rs --arg age "$1" --arg hist "$2" --arg queued "${3:-0}" --arg stale "${4:-0}" \
         --arg load "$(host_load_avg)" \
         --arg ok "${THEME_OK:-}" --arg warn "${THEME_WARN:-}" --arg dim "${THEME_DIM:-}" \
         --arg off "${THEME_RESET:-}" --arg color "${TABLE_COLOR:-0}" '
    def n(f): [.[] | select(f)] | length;
    def paint($c): if $color == "1" then $c + . + $off else . end;
    def clean: tostring | gsub("[[:cntrl:]]"; "") | if . == "" then "-" else . end;
    ([.[] | .cpu_pct // 0] | add // 0 | floor) as $cpu
    | (([.[] | .rss_kb // 0] | add // 0) / 1024 | floor) as $mem
    | n(.busy == true) as $busy
    | n(.status == "online" and .busy != true) as $idle
    | n(.status == "offline") as $offline
    | ($queued | tonumber? // 0) as $q
    | n(.version_status == "outdated") as $old
    | (($hist | split(" ") | map(tonumber? // empty)) + [$cpu]) as $h
    | (($h + [100]) | max) as $top
    | $cpu,
      ("  " + ("\($busy) busy" | if $busy > 0 then paint($ok) else . end)
       + " • \($idle) idle • \($offline) offline"
       + (if n(.error) > 0 then " • " + ("\(n(.error)) repo error" | paint($warn)) else "" end)
       + (if $q > 0 then " • " + ("\($q) run\(if $q == 1 then "" else "s" end) waiting"
             + (if $busy + $idle == 0 then ", no runners online" else "" end) | paint($warn))
          else "" end)
       + (if $old > 0 then " • " + ("\($old) out of date" | paint($warn)) else "" end)
       + (if ($h | max) > 0 then
            "   this machine: \($cpu)% CPU "
            + ($h[-24:] | map("▁▂▃▄▅▆▇█"[(. * 7 / $top | floor):][:1]) | add | paint($ok))
            + " \($mem)M"
          else "" end)
       + "   load \($load | split(" ")[0] // "-")"
       + ("   GitHub \($age)s ago" | paint($dim))
       + (if $stale == "1" then " " + ("(unreachable, retrying)" | paint($warn)) else "" end)),
      (.[] | [(.repo // "-"), (.name // "-"), (if .local == true then 1 else 0 end),
              (if .busy == true then 1 else 0 end), (.host // "-"),
              (.version_status // "unknown"), (.runner_version // "-")] | map(clean) | join("\t"))'
}

# Selection is remembered by runner, not row number, so it stays put
# when rows re-sort.
DASHBOARD_VIEW=""
DASHBOARD_KEYS=""
DASHBOARD_SUMMARY=""
DASHBOARD_HIST=""
DASHBOARD_QUEUED=0
DASHBOARD_STALE=0
DASHBOARD_NOTICE=""
SEL_KEY=""
SEL_INDEX=0

# Recompute live rows, the summary, and where the selection now sits.
_dashboard_update() {
  local has_color="$1" age out cpu
  [[ "$DASHBOARD_CACHE_STATUS" == "ok" ]] || return 0
  age=$(( SECONDS - DASHBOARD_CACHE_AT ))
  _live_snapshot
  DASHBOARD_VIEW=$(apply_live "$age" sorted <<<"$DASHBOARD_ROWS_CACHE")
  out=$(TABLE_COLOR="$has_color" _dashboard_digest "$age" "$DASHBOARD_HIST" \
          "$DASHBOARD_QUEUED" "$DASHBOARD_STALE" <<<"$DASHBOARD_VIEW")
  cpu="${out%%$'\n'*}"
  out="${out#*$'\n'}"
  DASHBOARD_SUMMARY="${out%%$'\n'*}"
  DASHBOARD_KEYS=""
  [[ "$out" == *$'\n'* ]] && DASHBOARD_KEYS="${out#*$'\n'}"
  DASHBOARD_HIST="${DASHBOARD_HIST:+$DASHBOARD_HIST }${cpu:-0}"
  # Keep the last ~24 samples ("100 " is 4 chars; 200 is ample).
  if (( ${#DASHBOARD_HIST} > 200 )); then
    DASHBOARD_HIST="${DASHBOARD_HIST: -160}"
    DASHBOARD_HIST="${DASHBOARD_HIST#* }"
  fi
  _dashboard_select 0
}

# Move the selection by $1 rows (0 = just re-anchor) and set SEL_*.
_dashboard_select() {
  local delta="$1" i=0 count=0 at=-1 line repo name
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    IFS=$'\t' read -r repo name _ <<<"$line"
    [[ "$repo"$'\t'"$name" == "$SEL_KEY" ]] && at=$count
    count=$((count + 1))
  done <<<"$DASHBOARD_KEYS"
  if (( count == 0 )); then SEL_KEY=""; SEL_INDEX=0; return 0; fi
  # Vanished runner (deleted, say): stay near the same row.
  (( at < 0 )) && at=$SEL_INDEX
  at=$(( at + delta ))
  (( at < 0 )) && at=0
  (( at >= count )) && at=$(( count - 1 ))
  SEL_INDEX=$at
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    if (( i == at )); then
      IFS=$'\t' read -r SEL_REPO SEL_NAME SEL_LOCAL SEL_BUSY SEL_HOST SEL_VSTATUS SEL_VERSION <<<"$line"
      SEL_KEY="$SEL_REPO"$'\t'"$SEL_NAME"
      break
    fi
    i=$((i + 1))
  done <<<"$DASHBOARD_KEYS"
  return 0
}

# Everything known about the selected runner, local or not.
_dashboard_info() {
  local etime
  etime=$(jq -r --arg repo "$SEL_REPO" --arg name "$SEL_NAME" \
    'select(.repo == $repo and .name == $name) | .etime // ""' <<<"$DASHBOARD_VIEW")
  jq -r --arg repo "$SEL_REPO" --arg name "$SEL_NAME" --arg uptime "$(fmt_etime "$etime")" '
    def clean: tostring | gsub("[[:cntrl:]]"; "");
    select(.repo == $repo and .name == $name)
    | "\(.name)",
      "  Repo:      \(.repo)",
      "  Host:      \(.host // "unknown (add it to the hosts file)")",
      "  Status:    \(.status)\(if .busy == true then ", busy" else "" end)",
      (if .job then "  Job:       \(.job)" else empty end),
      "  Last used: \(if .busy == true then "now"
                       elif .last_used then (.last_used | strflocaltime("%Y-%m-%d %H:%M"))
                       else "unknown (press u to look it up)" end)",
      (if .etime then "  Uptime:    \($uptime)" else empty end),
      (if .cpu_pct != null then "  CPU:       \(.cpu_pct)%" else empty end),
      (if .rss_kb != null then "  Memory:    \(.rss_kb / 1024 | floor)M" else empty end),
      (if .runner_version then "  Version:   \(.runner_version) (\(if .version_status == "outdated" then "out of date\(if .local then ", press g to update" else "" end)"
                                                              elif .version_status == "ok" then "latest" else "latest version unknown" end))" else empty end),
      (if .install_dir then "  Folder:    \(.install_dir)" else empty end),
      "  Labels:    \(.labels // [] | join(", "))",
      "  On GitHub: https://github.com/\(.repo)/settings/actions/runners"
    | clean' <<<"$DASHBOARD_VIEW"
}

# Run a one-key action on the selected runner.
_dashboard_act() {
  local action="$1" has_color="$2" label pid i
  [[ -n "$SEL_KEY" ]] || return 0
  label="actions.runner.${SEL_REPO//\//-}.${SEL_NAME}"
  if [[ "$SEL_LOCAL" != "1" && "$action" =~ ^(start|stop|logs|update)$ ]]; then
    local where="another machine"
    [[ "$SEL_HOST" != "-" ]] && where="$SEL_HOST"
    DASHBOARD_NOTICE="$SEL_NAME is on $where; $action it from there"
    return 0
  fi
  case "$action" in
    info)
      _screen_leave
      printf '\n'
      _dashboard_info
      _pause_for_keypress "$has_color"
      ;;
    logs)
      _screen_leave
      printf '\n'
      local_runner_logs "$label" || true
      _pause_for_keypress "$has_color"
      ;;
    delete)
      _screen_leave
      printf '\n'
      remove_runner "$SEL_REPO" "$SEL_NAME" || true
      _pause_for_keypress "$has_color"
      _dashboard_fetch_start
      ;;
    update)
      if [[ "$SEL_VSTATUS" != "outdated" ]]; then
        DASHBOARD_NOTICE="$SEL_NAME has no newer version to install (it's on $SEL_VERSION)"
        return 0
      fi
      local answer="" warning=""
      [[ "$SEL_BUSY" == "1" ]] && warning=" It is running a job, which will be cut off."
      printf '\n  Update %s from %s?%s [y/N] ' "$SEL_NAME" "$SEL_VERSION" "$warning"
      read -rsn 1 answer || true
      if [[ "$answer" != "y" && "$answer" != "Y" ]]; then
        DASHBOARD_NOTICE="left $SEL_NAME on $SEL_VERSION"
        return 0
      fi
      _screen_leave
      printf '\n\n'
      dispatch_subcommand update "$label" || true
      _pause_for_keypress "$has_color"
      _dashboard_fetch_start
      ;;
    start|stop)
      if [[ "$action" == "stop" && "$SEL_BUSY" == "1" ]]; then
        local answer=""
        printf '\n  %s is running a job, which will be cut off. Stop it anyway? [y/N] ' "$SEL_NAME"
        read -rsn 1 answer || true
        if [[ "$answer" != "y" && "$answer" != "Y" ]]; then
          DASHBOARD_NOTICE="left $SEL_NAME running"
          return 0
        fi
      fi
      local_runner_action "$action" "$label" >/dev/null 2>&1 || true
      # Report what happened, not what was asked for.
      for i in 1 2 3; do
        pid=$(local_runner_pid "$label")
        [[ "$action" == "start" && -n "$pid" ]] && break
        [[ "$action" == "stop" && -z "$pid" ]] && break
        sleep 1
      done
      if [[ "$action" == "start" ]]; then
        if [[ -n "$pid" ]]; then DASHBOARD_NOTICE="started $SEL_NAME; GitHub may take a moment to show it online"
        else DASHBOARD_NOTICE="could not start $SEL_NAME (press l for logs)"; fi
      else
        if [[ -z "$pid" ]]; then DASHBOARD_NOTICE="stopped $SEL_NAME"
        else DASHBOARD_NOTICE="$SEL_NAME is still shutting down"; fi
      fi
      _dashboard_fetch_start
      ;;
  esac
}

# Draw a full frame in one write, over the previous one. No clear-screen
# first, so there is no flicker.
_dashboard_paint() {
  local has_color="$1" refresh="$2" frame
  if [[ $has_color -eq 1 ]]; then
    DASHBOARD_LINES=$(stty size 2>/dev/null | awk '{print $1}')
    frame=$(render_dashboard "$has_color" "$refresh")
    printf '\033[H%s\033[K\n\033[J' "${frame//$'\n'/$'\033[K\n'}"
  else
    render_dashboard "$has_color" "$refresh"
  fi
}

# Poll GitHub in the background so key presses and local stats never
# wait on the network. The result lands by rename, so a half-written
# file is never read. A failed poll keeps the last good data on screen.
DASHBOARD_DIR=""
DASHBOARD_FETCH_PID=""
DASHBOARD_TOOL_CHECK_AT=""
DASHBOARD_NEW_VERSION=""
_dashboard_fetch_start() {
  [[ -n "$DASHBOARD_FETCH_PID" ]] && return 0
  [[ -n "$DASHBOARD_DIR" ]] || DASHBOARD_DIR=$(mktemp -d)
  local out="$DASHBOARD_DIR/rows" check_tool=0
  rm -f "$out"
  # Look for a new release on opening, then daily (see newer_tool_version).
  if [[ -z "$DASHBOARD_TOOL_CHECK_AT" ]] || (( SECONDS - DASHBOARD_TOOL_CHECK_AT >= 86400 )); then
    DASHBOARD_TOOL_CHECK_AT=$SECONDS
    [[ -n "${GH_NO_EXTENSION_UPDATE_NOTIFIER:-}" ]] || check_tool=1
  fi
  (
    trap - EXIT
    if [[ $check_tool -eq 1 ]]; then
      ( newer_tool_version >"$out.tool.tmp" && mv "$out.tool.tmp" "$out.tool" ) &
    fi
    _dashboard_refresh_cache
    wait
    printf '%s %s\n%s\n' "$DASHBOARD_CACHE_STATUS" "${DASHBOARD_QUEUED:-0}" "$DASHBOARD_ROWS_CACHE" >"$out.tmp"
    mv "$out.tmp" "$out"
  ) </dev/null >/dev/null 2>&1 &
  DASHBOARD_FETCH_PID=$!
}
_dashboard_fetch_poll() {
  [[ -n "$DASHBOARD_FETCH_PID" ]] || return 0
  kill -0 "$DASHBOARD_FETCH_PID" 2>/dev/null && return 0
  wait "$DASHBOARD_FETCH_PID" 2>/dev/null || true
  DASHBOARD_FETCH_PID=""
  if [[ -f "$DASHBOARD_DIR/rows.tool" ]]; then
    DASHBOARD_NEW_VERSION=$(cat "$DASHBOARD_DIR/rows.tool")
    rm -f "$DASHBOARD_DIR/rows.tool"
  fi
  local data="" status rows=""
  [[ -s "$DASHBOARD_DIR/rows" ]] && data=$(cat "$DASHBOARD_DIR/rows")
  status="${data%%$'\n'*}"
  [[ "$data" == *$'\n'* ]] && rows="${data#*$'\n'}"
  # Every repo failing means GitHub is unreachable: keep showing the last
  # good data, marked stale, rather than a screen of errors.
  if [[ "$DASHBOARD_CACHE_STATUS" == "ok" && -n "$DASHBOARD_ROWS_CACHE" ]] \
     && [[ "$status" != "ok "* || ( "$rows" == *'"error":'* && "$rows" != *'"name":'* ) ]]; then
    DASHBOARD_STALE=1
    DASHBOARD_RETRY_AT=$SECONDS
    return 0
  fi
  DASHBOARD_STALE=0
  DASHBOARD_CACHE_AT=$SECONDS
  DASHBOARD_RETRY_AT=$SECONDS
  DASHBOARD_CACHE_STATUS="${status%% *}"
  DASHBOARD_QUEUED="${status#* }"
  DASHBOARD_ROWS_CACHE="$rows"
  [[ -n "$DASHBOARD_CACHE_STATUS" ]] || DASHBOARD_CACHE_STATUS="fetch_error"
  return 0
}

render_dashboard() {
  local has_color="$1"
  local refresh="${2:-30}"
  render_repl_banner "$has_color"
  echo

  case "${DASHBOARD_CACHE_STATUS:-no_config}" in
    ok)
      printf '%s\n\n' "$DASHBOARD_SUMMARY"
      # Keep the frame inside the window so redraws don't scroll: show a
      # window of rows around the selection.
      local max=$(( ${DASHBOARD_LINES:-0} - 11 ))
      [[ -z "${DASHBOARD_NEW_VERSION:-}" ]] || max=$(( max - 1 ))
      (( max < 3 )) && max=1000
      TABLE_COLOR="$has_color" render_table "$DASHBOARD_VIEW" \
        | awk -v max="$max" -v sel="$(( SEL_INDEX + 1 ))" -v color="$has_color" '
        NR <= 2 { print; next }
        { row[NR - 2] = $0; n = NR - 2 }
        END {
          first = 1
          if (n > max && sel > max) first = sel - max + 1
          last = first + max - 1; if (last > n) last = n
          for (i = first; i <= last; i++) {
            line = row[i]
            if (i == sel && color) {
              gsub(/\033\[0m/, "\033[0;7m", line)
              line = "\033[7m" line "\033[0m"
            }
            print line
          }
          if (n > max) printf "  rows %d-%d of %d\n", first, last, n
        }'
      [[ -n "$DASHBOARD_NOTICE" ]] && printf '\n  %s%s%s\n' "$THEME_WARN" "$DASHBOARD_NOTICE" "$THEME_RESET"
      ;;
    fetch_error)
      # shellcheck disable=SC2016 # backticks intentional in the hint
      printf '\033[33m(could not fetch runner status — check `gh auth status` and try [r])\033[0m\n'
      ;;
    loading)
      echo "loading runners..."
      ;;
    no_config|*)
      local cfg="${CONFIG_FILE:-$(config_path)}"
      cat <<EOF
no fleet configured yet. add one repo per line to:
  $cfg

press [a] to add a repo, or:
  mkdir -p $(dirname "$cfg")
  printf 'acme-corp/api\nacme-corp/web\n' > $cfg
EOF
      ;;
  esac
  echo
  render_repl_footer "$has_color" "$refresh"
}

handle_repl_line() {
  local has_color="$1"; shift
  local line="$*"

  line="${line#"${line%%[![:space:]]*}"}"
  line="${line%"${line##*[![:space:]]}"}"
  [[ -z "$line" ]] && return 0
  history -s -- "$line" 2>/dev/null || true

  case "$line" in
    /help|/?|help|"?")
      repl_help
      ;;
    /quit|/exit|exit|quit)
      DASHBOARD_QUIT=1
      ;;
    /clear|clear)
      # The dashboard loop redraws after every command anyway, so this
      # is effectively a no-op slash that returns to the dashboard.
      :
      ;;
    /repos)
      local f="${CONFIG_FILE:-$(config_path)}"
      if [[ -f "$f" ]]; then
        echo "# $f"; cat "$f"
      else
        echo "(no config file at $f — type \`add OWNER/REPO\` to create it)"
      fi
      ;;
    /*)
      echo "unknown slash command: $line"
      echo "type /help"
      ;;
    *)
      local words=()
      while IFS= read -r w; do
        [[ -n "$w" ]] && words+=("$w")
      done < <(printf '%s' "$line" | xargs -n 1 printf '%s\n' 2>/dev/null || printf '%s' "$line")
      [[ ${#words[@]} -eq 0 ]] && return 0

      local first="${words[0]}"
      case "$first" in
        l|ls) words[0]="list" ;;
        r)    words[0]="restart" ;;
        s)    words[0]="start" ;;
        x)    words[0]="stop" ;;
        n)    words[0]="notify" ;;
        w)    words[0]="watch" ;;
        a)    words[0]="add" ;;
      esac
      case "${words[0]}" in
        list|status|local|start|stop|restart|logs|notify|watch|add|remove|stats|update|doctor|info|setup|theme|last-used)
          dispatch_subcommand "${words[@]}" || true
          ;;
        *)
          dispatch_subcommand list "${words[@]}" || true
          ;;
      esac
      ;;
  esac
}

_pause_for_keypress() {
  local has_color="$1"
  if [[ $has_color -eq 1 ]]; then
    printf '\n\033[2m── press any key to return to the dashboard (q to quit) ──\033[0m'
  else
    printf '\n-- press any key to return to the dashboard (q to quit) --'
  fi
  local key
  read -rsn 1 key 2>/dev/null || true
  printf '\n'
  # Treat 'q' as quit-from-anywhere so the user has a consistent way
  # out without bouncing back to the dashboard first.
  if [[ "$key" == "q" || "$key" == "Q" ]]; then
    DASHBOARD_QUIT=1
  fi
}

# Drop into a single-line command prompt below the dashboard. Optional
# second arg is a literal prefix prepended to whatever the user types,
# so the [/] and [a] shortcuts can route into slash/add flows without
# relying on bash 4's `read -e -i` (macOS default is bash 3.2).
prompt_and_run() {
  local has_color="$1"
  local prefix="${2:-}"
  local prompt_marker
  if [[ $has_color -eq 1 ]]; then
    prompt_marker="${THEME_PROMPT}❯${THEME_RESET}"
  else
    prompt_marker='>'
  fi
  echo
  # Show explicit "how to go back" hint so users don't feel trapped in
  # command mode with no obvious exit. Empty Enter or Ctrl-D returns
  # to the dashboard immediately (no "press any key" required).
  if [[ $has_color -eq 1 ]]; then
    printf '\033[2m  (type a command and press Enter, or press Enter alone / Ctrl-D to go back)\033[0m\n'
  else
    printf '  (type a command and press Enter, or press Enter alone / Ctrl-D to go back)\n'
  fi
  if [[ -n "$prefix" ]]; then
    printf '%s %s' "$prompt_marker" "$prefix"
  else
    printf '%s ' "$prompt_marker"
  fi
  local line
  if ! IFS= read -r line; then
    # Ctrl-D / EOF — silent return to dashboard.
    echo
    return 0
  fi
  # Empty Enter (no prefix to combine) — also silent return.
  if [[ -z "$line" && -z "$prefix" ]]; then
    return 0
  fi
  echo
  handle_repl_line "$has_color" "${prefix}${line}"
  _pause_for_keypress "$has_color"
}

# The active monitoring loop: dashboard + key handler. Refreshes every
# REFRESH seconds (default 30). Single-key controls below the dashboard.
# Update this tool, then reopen the dashboard on the new version.
_dashboard_self_update() {
  local has_color="$1" refresh="$2" self="$SELF"
  if [[ -z "$DASHBOARD_NEW_VERSION" ]]; then
    DASHBOARD_NOTICE="no newer version found (this is v$VERSION)"
    return 0
  fi
  _screen_leave
  printf '\n'
  if [[ "$self" != */extensions/gh-runner-status/* ]]; then
    echo "This copy wasn't installed with gh, so update it where it came from:"
    echo "  $self"
    _pause_for_keypress "$has_color"
    return 0
  fi
  echo "Updating to v$DASHBOARD_NEW_VERSION..."
  if ! gh extension upgrade gh-runner-status; then
    echo "Update failed; still on v$VERSION."
    _pause_for_keypress "$has_color"
    return 0
  fi
  # exec skips the EXIT trap, so tidy up here.
  if [[ -n "$DASHBOARD_FETCH_PID" ]]; then
    kill "$DASHBOARD_FETCH_PID" 2>/dev/null || true
    wait "$DASHBOARD_FETCH_PID" 2>/dev/null || true
  fi
  _on_exit
  exec "$self" --config "$CONFIG_FILE" watch "$refresh"
}

dashboard_loop() {
  local refresh="${1:-30}"
  local has_color=0
  [[ -t 1 ]] && has_color=1
  DASHBOARD_QUIT=0
  DASHBOARD_ROWS_CACHE=""
  DASHBOARD_CACHE_AT=0
  DASHBOARD_RETRY_AT=0
  DASHBOARD_TOOL_CHECK_AT=""
  DASHBOARD_NEW_VERSION=""
  local redraw_only=0 notice_at=0

  # Quit-confirmation state (Claude-Code style): the first Ctrl-D /
  # Esc press arms a quit-pending flag that expires after 3s. A
  # second press within that window actually quits. `q` is explicit
  # and quits on a single press.
  local quit_pending_at=0
  local quit_pending_reason=""
  # One-shot hint when read returns EOF — see the rc=1 branch below.
  local eof_warned=0
  dlog "dashboard_loop start refresh=${refresh}s tty_in=$( [[ -t 0 ]] && echo yes || echo no ) tty_out=$( [[ -t 1 ]] && echo yes || echo no )"

  trap 'echo; DASHBOARD_QUIT=1' INT

  local tick="${GH_RUNNER_STATUS_TICK:-2}"
  [[ "$tick" =~ ^[1-9][0-9]*$ ]] || tick=2
  DASHBOARD_CACHE_STATUS="loading"
  [[ $has_color -eq 1 ]] && printf '\033[H\033[2J'
  _dashboard_fetch_start

  while [[ $DASHBOARD_QUIT -eq 0 ]]; do
    # Expire pending quit after 3s.
    if (( quit_pending_at > 0 && SECONDS - quit_pending_at > 3 )); then
      quit_pending_at=0
      quit_pending_reason=""
    fi

    _dashboard_fetch_poll
    if (( SECONDS - DASHBOARD_RETRY_AT >= refresh )); then
      _dashboard_fetch_start
    fi
    [[ -z "$DASHBOARD_NOTICE" ]] && notice_at=0
    if [[ -n "$DASHBOARD_NOTICE" ]]; then
      (( notice_at == 0 )) && notice_at=$SECONDS
      if (( SECONDS - notice_at > 5 )); then DASHBOARD_NOTICE=""; notice_at=0; fi
    fi
    _screen_enter
    # Moving the selection redraws from memory, so it feels instant.
    [[ $redraw_only -eq 1 ]] || _dashboard_update "$has_color"
    redraw_only=0
    _dashboard_paint "$has_color" "$refresh"

    # If a quit is pending, surface the confirm hint right above the
    # input line so the user sees how to confirm or back out.
    if [[ -n "$quit_pending_reason" ]]; then
      if [[ $has_color -eq 1 ]]; then
        printf '\033[33m  press %s again to quit (or any other key to cancel)\033[0m\n' "$quit_pending_reason"
      else
        printf '  press %s again to quit (or any other key to cancel)\n' "$quit_pending_reason"
      fi
    fi

    # Redraw sooner while a fetch is in flight so results show promptly.
    local wait_for=$tick
    [[ -n "$DASHBOARD_FETCH_PID" ]] && wait_for=1
    local key="" rc=0
    local read_started=$SECONDS
    # `|| rc=$?`: a timeout is a non-zero return, which under `set -e`
    # would otherwise kill the dashboard on its first tick.
    IFS= read -rsn 1 -t "$wait_for" key || rc=$?
    local read_elapsed=$(( SECONDS - read_started ))
    # Timeout: bash 4+ returns >128; bash 3.2 returns 1, same as EOF, so
    # tell them apart by whether we actually waited.
    if (( rc > 128 || (rc == 1 && read_elapsed >= 1) )); then
      continue
    fi

    # `read -t` returns rc=1 on EOF/closed stdin. That can happen
    # for many reasons besides a deliberate Ctrl-D press (terminal
    # multiplexer reattaching, gh wrapper closing fd 0, etc.), so we
    # don't tie it to the destructive quit action — too many false
    # positives, including a deterministic ~60s exit in some shells.
    # Show a one-time hint and ignore. `q` and Esc are the reliable
    # quit paths.
    if [[ $rc -eq 1 ]]; then
      dlog "read rc=1 (EOF) elapsed=${read_elapsed}s — ignoring (use q or Esc to quit)"
      # bash `read -t` returns rc=1 on EOF, but EOF can come from
      # many sources besides a deliberate Ctrl-D press: closed pipe,
      # terminal multiplexer reattaching, wrapper process churn.
      # Treating that as "user pressed Ctrl-D" caused spurious
      # exits after ~60s in some terminals. Don't auto-quit; show
      # a one-time hint and continue. `q` and Esc still quit.
      if [[ $eof_warned -ne 1 ]]; then
        eof_warned=1
        echo
        if [[ $has_color -eq 1 ]]; then
          printf '%s  (stdin glitch; use [q] or Esc to quit cleanly)%s\n' "$THEME_WARN" "$THEME_RESET"
        else
          printf '  (stdin glitch; use [q] or Esc to quit cleanly)\n'
        fi
        sleep 1
      fi
      continue
    fi

    case "$key" in
      q|Q) DASHBOARD_QUIT=1 ;;
      $'\e')
        # `\e` is both lone Esc AND the first byte of escape sequences.
        # Distinguish by reading follow-up bytes — bash 4+ can use a
        # 50ms fractional timeout, bash 3.2 waits up to 1s (arrow
        # keys return at once; only a lone Esc is delayed).
        local _rest=""
        _read_short_peek _rest || true
        if [[ -n "$_rest" ]]; then
          quit_pending_at=0; quit_pending_reason=""
          case "$_rest" in
            '[A'|'OA') _dashboard_select -1; redraw_only=1 ;;
            '[B'|'OB') _dashboard_select 1;  redraw_only=1 ;;
          esac
        else
          if [[ "$quit_pending_reason" == "Esc" ]]; then
            DASHBOARD_QUIT=1
          else
            quit_pending_at=$SECONDS
            quit_pending_reason="Esc"
          fi
        fi
        ;;
      r|R)
        _dashboard_fetch_start
        quit_pending_at=0; quit_pending_reason=""
        ;;
      h|H|"?")
        quit_pending_at=0; quit_pending_reason=""
        _screen_leave
        printf '\n'
        repl_help
        _pause_for_keypress "$has_color"
        ;;
      c|C)
        quit_pending_at=0; quit_pending_reason=""
        _screen_leave
        prompt_and_run "$has_color"
        _dashboard_fetch_start
        ;;
      a|A)
        quit_pending_at=0; quit_pending_reason=""
        _screen_leave
        prompt_and_run "$has_color" "add "
        _dashboard_fetch_start
        ;;
      k|K) _dashboard_select -1; redraw_only=1 ;;
      j|J) _dashboard_select 1;  redraw_only=1 ;;
      i|I|"") _dashboard_act info "$has_color" ;;
      l|L) _dashboard_act logs "$has_color" ;;
      s|S) _dashboard_act start "$has_color" ;;
      x|X) _dashboard_act stop "$has_color" ;;
      d|D) _dashboard_act delete "$has_color" ;;
      g|G) _dashboard_act update "$has_color" ;;
      u|U)
        quit_pending_at=0; quit_pending_reason=""
        _screen_leave
        echo
        handle_repl_line "$has_color" "last-used"
        _pause_for_keypress "$has_color"
        _dashboard_fetch_start
        ;;
      v|V)
        quit_pending_at=0; quit_pending_reason=""
        _dashboard_self_update "$has_color" "$refresh"
        ;;
      t|T)
        # Cycle through themes: dark → neon → light → dark.
        quit_pending_at=0; quit_pending_reason=""
        local cur="${GH_RUNNER_STATUS_THEME:-dark}" next=""
        case "$cur" in
          dark)  next="neon" ;;
          neon)  next="light" ;;
          light) next="dark" ;;
          *)     next="dark" ;;
        esac
        export GH_RUNNER_STATUS_THEME="$next"
        _theme_init
        _save_setting theme "$next"
        dlog "theme cycle: $cur -> $next"
        ;;
      *)
        # Any other key cancels a pending quit and shows the help hint.
        quit_pending_at=0; quit_pending_reason=""
        if [[ $has_color -eq 1 ]]; then
          printf '\r\033[2m  (unknown key — press [h] for help, [q] to quit)\033[0m'
        else
          printf '\r  (unknown key — press [h] for help, [q] to quit)'
        fi
        sleep 1
        ;;
    esac
  done

  trap - INT
  if [[ -n "$DASHBOARD_FETCH_PID" ]]; then
    kill "$DASHBOARD_FETCH_PID" 2>/dev/null || true
    wait "$DASHBOARD_FETCH_PID" 2>/dev/null || true
  fi
  _screen_leave
  if [[ $has_color -eq 1 ]]; then
    printf '\033[2mbye!\033[0m\n'
  else
    echo "bye!"
  fi
}

interactive_mode() {
  dashboard_loop 30
}
