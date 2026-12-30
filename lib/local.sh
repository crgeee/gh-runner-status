# shellcheck shell=bash
# Runners installed on this machine: find, measure, control, remove.
# Part of gh-runner-status; sourced, not run.

# ---------------------------------------------------------------------------
# Local: discover and control runners installed on this machine
# ---------------------------------------------------------------------------

detect_os() {
  case "$(uname -s)" in
    Darwin) echo "macos" ;;
    Linux)  echo "linux" ;;
    *)      echo "unsupported" ;;
  esac
}

# ---------------------------------------------------------------------------
# Host / runner metrics — used by the dashboard and `local` table
# ---------------------------------------------------------------------------

# Pretty host uptime ("5d 2h", "1h 14m", "23m"). Cross-platform via
# `uptime` parsing — both macOS and Linux print "up X..." in the prefix.
host_uptime_pretty() {
  uptime 2>/dev/null \
    | sed -E 's/^[^,]*up *([^,]+).*$/\1/' \
    | sed -E 's/^[[:space:]]+|[[:space:]]+$//g' \
    | sed -E 's/ days?,? */d /;s/ hrs?,? */h /;s/ mins?,? */m /' \
    | sed -E 's/:([0-9]+) *$/h \1m/' \
    | sed -E 's/[[:space:]]+/ /g'
}

host_load_avg() {
  uptime 2>/dev/null \
    | sed -E 's/.*load averages?: *//' \
    | sed -E 's/,/ /g' \
    | awk '{print $1, $2, $3}'
}

# Used / total memory, like "8.2/16G". macOS uses sysctl + vm_stat;
# Linux reads /proc/meminfo. Returns "?/?" if neither path works.
host_mem_pretty() {
  local os used_bytes total_bytes
  os=$(detect_os)
  case "$os" in
    macos)
      total_bytes=$(sysctl -n hw.memsize 2>/dev/null || echo 0)
      local pagesize active wired
      pagesize=$(vm_stat 2>/dev/null | head -1 | awk -F'of ' '{print $2}' | tr -dc '0-9')
      active=$(vm_stat 2>/dev/null | awk '/Pages active/ {gsub(/\./,""); print $3}')
      wired=$(vm_stat 2>/dev/null | awk '/Pages wired down/ {gsub(/\./,""); print $4}')
      if [[ -n "$pagesize" && -n "$active" && -n "$wired" ]]; then
        used_bytes=$(( (active + wired) * pagesize ))
      else
        used_bytes=0
      fi
      ;;
    linux)
      if [[ -r /proc/meminfo ]]; then
        local total_kb avail_kb
        total_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
        avail_kb=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
        total_bytes=$(( total_kb * 1024 ))
        used_bytes=$(( (total_kb - avail_kb) * 1024 ))
      else
        echo "?/?"
        return 0
      fi
      ;;
    *)
      echo "?/?"
      return 0
      ;;
  esac

  if [[ "$total_bytes" -le 0 ]]; then
    echo "?/?"
    return 0
  fi

  awk -v u="$used_bytes" -v t="$total_bytes" 'BEGIN {
    gb = 1073741824
    printf "%.1f/%.1fG", u/gb, t/gb
  }'
}

# Single-line summary for the dashboard banner: "uptime: 5d 2h • load: 1.2 1.4 1.5 • mem: 8.2/16G"
host_summary() {
  local up load mem
  up=$(host_uptime_pretty 2>/dev/null || echo "?")
  load=$(host_load_avg 2>/dev/null || echo "? ? ?")
  mem=$(host_mem_pretty 2>/dev/null || echo "?/?")
  printf 'uptime: %s • load: %s • mem: %s' "$up" "$load" "$mem"
}

# Resolve the PID of a running runner service. Empty string if not running.
local_runner_pid() {
  validate_runner_name "$1" >/dev/null 2>&1 || { echo ""; return 0; }
  local name="$1"
  local os
  os=$(detect_os)
  case "$os" in
    macos)
      # Plain `launchctl list` (no arg) prints "PID\tEXIT\tLABEL" rows;
      # column 1 is the PID, "-" when the agent is not running.
      local pid
      pid=$(launchctl list 2>/dev/null | awk -v n="$name" '$NF==n && $1 != "-" {print $1}')
      echo "${pid:-}"
      ;;
    linux)
      local pid
      pid=$(systemctl --user show -P MainPID "$name" 2>/dev/null)
      [[ -z "$pid" || "$pid" == "0" ]] && pid=$(systemctl show -P MainPID "$name" 2>/dev/null)
      [[ "$pid" == "0" ]] && pid=""
      echo "${pid:-}"
      ;;
    *)
      echo ""
      ;;
  esac
}

# ---------------------------------------------------------------------------
# Runner version detection + GitHub Releases lookup
# ---------------------------------------------------------------------------

# Find the install directory for a given LaunchAgent label / systemd
# unit by reading WorkingDirectory from the service definition.
local_runner_install_dir() {
  local name="$1"
  validate_runner_name "$name" >/dev/null 2>&1 || { echo ""; return 0; }
  local os
  os=$(detect_os)
  case "$os" in
    macos)
      local plist="$HOME/Library/LaunchAgents/${name}.plist"
      [[ -f "$plist" ]] || { echo ""; return 0; }
      plutil -extract WorkingDirectory raw -o - "$plist" 2>/dev/null || echo ""
      ;;
    linux)
      systemctl --user show -P WorkingDirectory "$name" 2>/dev/null \
        || systemctl show -P WorkingDirectory "$name" 2>/dev/null \
        || echo ""
      ;;
    *) echo "" ;;
  esac
}

# Read the installed Actions Runner version from the bin.X.Y.Z/
# directories the runner installer leaves in place. Highest-versioned
# dir is the active install. This avoids spawning Runner.Listener
# (~30ms per call) — important for dashboards refreshing every 30s
# across N runners.
local_runner_version() {
  local name="$1"
  local dir
  dir=$(local_runner_install_dir "$name")
  [[ -z "$dir" ]] && { echo ""; return 0; }
  # `bin` is what the runner executes: a link to bin.X.Y.Z after a
  # self-update, or a plain folder after an install or `update`, in which
  # case any bin.X.Y.Z beside it are leftovers.
  local v
  v=$(sed -n 's|.*"Runner.Listener/\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)".*|\1|p' \
    "$dir/bin/Runner.Listener.deps.json" 2>/dev/null | head -1) || true
  [[ -n "$v" ]] && { echo "$v"; return 0; }
  # Match `bin.<digits>.<digits>.<digits>` exactly. Strip the path
  # prefix BEFORE sorting so dotted directory names (e.g.
  # /opt/actions-runner.v2/bin.2.334.0) don't confuse the
  # dot-delimited version sort.
  find "$dir" -maxdepth 1 -type d -name 'bin.[0-9]*.[0-9]*.[0-9]*' 2>/dev/null \
    | sed 's|.*/bin\.||' \
    | sort -t. -k1,1n -k2,2n -k3,3n \
    | tail -1
}

# Walk a PID and all its descendants, returning a space-separated list
# of every PID in the tree. Used so per-runner CPU/MEM totals reflect
# the whole agent (runsvc.sh wrapper + Runner.Listener node process +
# any active worker children when a job is running).
_pids_under() {
  local root="$1"
  [[ -z "$root" ]] && return 0
  echo "$root"
  local children
  children=$(pgrep -P "$root" 2>/dev/null || true)
  [[ -z "$children" ]] && return 0
  while IFS= read -r c; do
    [[ -n "$c" ]] && _pids_under "$c"
  done <<<"$children"
}

# Given a PID, return "etime|cpu|rss_kb|jobs" summed across the whole
# process tree (so the wrapper bash + Runner.Listener + workers all
# get counted). `jobs` is the count of descendants beyond the agent
# itself — a rough "is this runner doing real work" proxy that
# complements the GitHub API's `busy` field.
local_runner_metrics_for_pid() {
  local pid="$1"
  [[ -z "$pid" ]] && { echo "|||"; return 0; }
  local pid_list
  pid_list=$(_pids_under "$pid" | awk 'NF' | paste -sd, -)
  [[ -z "$pid_list" ]] && { echo "|||"; return 0; }

  # Tree size minus 3 = "active jobs" — the baseline tree is
  #   runsvc.sh (bash)  →  node runtime  →  Runner.Listener
  # Anything beyond that is a Runner.Worker handling an actual job
  # (or the workflow steps spawned by the worker).
  local tree_size jobs
  tree_size=$(awk -F, '{print NF}' <<<"$pid_list")
  jobs=$(( tree_size - 3 ))
  (( jobs < 0 )) && jobs=0

  # ps -o ...= suppresses the header. -p accepts a comma-separated PID
  # list on both macOS BSD ps and Linux GNU ps.
  # If ps prints nothing (process exited between PID lookup and now),
  # emit empty fields so callers can render `-` instead of fabricating
  # 0.0%/0K which reads as "running but idle".
  ps -o etime=,pcpu=,rss= -p "$pid_list" 2>/dev/null | awk -v jobs="$jobs" '
    NR == 1 { etime = $1 }
    { cpu += $2; rss += $3 }
    END {
      if (NR == 0) print "|||"
      else printf "%s|%.1f|%d|%d", etime, cpu, rss, jobs
    }
  '
}

# Format kilobyte count as "45M" or "1.2G" for compact display.
fmt_rss() {
  local kb="$1"
  [[ -z "$kb" || "$kb" == "0" ]] && { echo "-"; return 0; }
  awk -v k="$kb" 'BEGIN {
    if (k >= 1048576)      printf "%.1fG", k/1048576
    else if (k >= 1024)    printf "%dM", k/1024
    else                   printf "%dK", k
  }'
}

# Format ps etime ("DD-HH:MM:SS" or "HH:MM:SS" or "MM:SS") into "5d 2h" style.
fmt_etime() {
  local e="$1"
  [[ -z "$e" ]] && { echo "-"; return 0; }
  awk -v t="$e" 'BEGIN {
    n = split(t, a, "-")
    days = 0; rest = t
    if (n == 2) { days = a[1]; rest = a[2] }
    n2 = split(rest, b, ":")
    if (n2 == 3) { h = b[1]; m = b[2] }
    else if (n2 == 2) { h = 0; m = b[1] }
    else { h = 0; m = 0 }
    if (days > 0) printf "%dd %dh", days, h
    else if (h > 0) printf "%dh %dm", h, m
    else printf "%dm", m
  }'
}

list_local_runners() {
  local os
  os=$(detect_os)
  case "$os" in
    macos)
      # GitHub's installer drops a plist named `actions.runner.<owner>-<repo>.<runner>.plist`
      local agents_dir="$HOME/Library/LaunchAgents"
      [[ -d "$agents_dir" ]] || return 0
      find "$agents_dir" -maxdepth 1 -name 'actions.runner.*.plist' -print 2>/dev/null \
        | sed 's|.*/||;s|\.plist$||'
      ;;
    linux)
      # systemctl pattern; user services first, then system. Dedupe
      # output so a runner registered in both managers doesn't appear
      # twice. `|| true` swallows missing-D-Bus-session failures
      # (common under cron without lingering enabled).
      {
        systemctl --user list-units --type=service --all --no-legend 'actions.runner.*' 2>/dev/null || true
        systemctl list-units --type=service --all --no-legend 'actions.runner.*' 2>/dev/null || true
      } | awk '{print $1}' | sed 's|\.service$||' | awk 'NF' | sort -u
      ;;
    *)
      echo "error: local runner control not supported on this OS" >&2
      return 1
      ;;
  esac
}

# `remove [OWNER/REPO] NAME_OR_ID [--yes]` — unregister a runner from
# GitHub. For one installed here, also stop and uninstall its background
# service (which would otherwise keep retrying a dead registration). The
# runner's folder is never deleted.
remove_runner() {
  local yes=0 args=() a
  for a in "$@"; do
    case "$a" in
      -y|--yes) yes=1 ;;
      *) args+=("$a") ;;
    esac
  done
  local repos=() target="" r
  case "${#args[@]}" in
    1)
      target="${args[0]}"
      while IFS= read -r r; do
        [[ -n "$r" ]] && repos+=("$r")
      done < <(read_config_optional "${CONFIG_FILE:-$(config_path)}")
      ;;
    2) repos=("${args[0]}"); target="${args[1]}" ;;
  esac
  if [[ -z "$target" || "$target" == */* || ${#repos[@]} -eq 0 ]]; then
    echo "error: remove needs a runner name or id" >&2
    echo "usage: remove [OWNER/REPO] RUNNER_NAME_OR_ID [--yes]" >&2
    return 2
  fi

  local matches="" found json
  for r in "${repos[@]}"; do
    validate_repo "$r" || return 2
    if ! json=$(gh api "repos/${r}/actions/runners" --paginate 2>/dev/null); then
      echo "error: could not list runners in $r" >&2
      return 1
    fi
    found=$(jq -r --arg t "$target" --arg repo "$r" '.runners[]
      | select(.name == $t or (.id | tostring) == $t)
      | [$repo, .id, .busy, .status, .name] | @tsv' <<<"$json")
    [[ -n "$found" ]] && matches+="$found"$'\n'
  done
  matches="${matches%$'\n'}"
  if [[ -z "$matches" ]]; then
    echo "error: no runner named '$target' in ${repos[*]}" >&2
    return 1
  fi
  if [[ "$matches" == *$'\n'* ]]; then
    echo "error: '$target' matches more than one runner; use: remove OWNER/REPO NAME" >&2
    return 1
  fi

  local repo id busy status name label dir
  IFS=$'\t' read -r repo id busy status name <<<"$matches"
  if [[ "$busy" == "true" ]]; then
    echo "error: $name is running a job; wait for it to finish or stop it first" >&2
    return 1
  fi
  label="actions.runner.${repo//\//-}.${name}"
  dir=""
  if list_local_runners 2>/dev/null | grep -Fxq "$label"; then
    dir=$(local_runner_install_dir "$label")
  fi

  echo "This unregisters $name ($status) from $repo."
  if [[ -n "$dir" ]]; then
    echo "It also stops and uninstalls its service on this machine."
    echo "The folder $dir is kept."
  else
    echo "It isn't installed on this machine, so any service on its own host stays there."
  fi
  if [[ $yes -ne 1 ]]; then
    if [[ ! -t 0 ]]; then
      echo "error: not a terminal; pass --yes to confirm" >&2
      return 2
    fi
    local answer=""
    printf 'Type the runner name to confirm: '
    IFS= read -r answer || true
    if [[ "$answer" != "$name" ]]; then
      echo "cancelled; nothing was changed"
      return 0
    fi
  fi

  if ! gh api "repos/${repo}/actions/runners/${id}" -X DELETE >/dev/null 2>&1; then
    echo "error: GitHub refused to remove $name; nothing was changed" >&2
    return 1
  fi
  echo "unregistered $name from $repo"
  [[ -z "$dir" ]] && return 0
  if [[ "$(detect_os)" == "macos" && -x "$dir/svc.sh" ]] \
     && ( cd "$dir" && ./svc.sh uninstall ) >/dev/null 2>&1; then
    echo "service uninstalled; folder kept at $dir"
  else
    echo "warning: could not uninstall the service. Run it by hand:" >&2
    echo "  cd '$dir' && sudo ./svc.sh stop && sudo ./svc.sh uninstall   (no sudo on macOS)" >&2
    return 1
  fi
}

# Accept a short runner name (e.g. `runner-1`) or a full LaunchAgent
# label (e.g. `actions.runner.acme-api.runner-1`) and resolve to the
# canonical full label by matching against installed runners. Useful
# because users see the short name in the table and would rather not
# type the full namespace just to control a runner.
#
# Errors with disambiguation help when the short name is ambiguous.
_resolve_runner_label() {
  local input="$1"
  # Already a full label?
  if [[ "$input" == actions.runner.* ]]; then
    echo "$input"
    return 0
  fi
  # Capture both stdout AND exit code so we surface OS-unsupported as
  # a real error instead of a misleading "no runner matching".
  local raw rc
  raw=$(list_local_runners 2>&1)
  rc=$?
  if [[ $rc -ne 0 ]]; then
    echo "$raw" >&2
    return $rc
  fi
  local matches
  matches=$(echo "$raw" | awk -v n="$input" '
    BEGIN { count = 0 }
    {
      # short name = everything after the last dot in the label
      n_idx = match($0, /[^.]+$/)
      short = substr($0, n_idx)
      if (short == n) { found[count++] = $0 }
    }
    END {
      for (i = 0; i < count; i++) print found[i]
    }
  ')

  local match_count
  match_count=$(printf '%s' "$matches" | awk 'NF{c++} END{print c+0}')
  if [[ "$match_count" -eq 0 ]]; then
    echo "error: no local runner matching '$input' (try \`local\` to list)" >&2
    return 1
  elif [[ "$match_count" -gt 1 ]]; then
    {
      echo "error: '$input' is ambiguous — multiple matches:"
      while IFS= read -r m; do
        [[ -n "$m" ]] && echo "  $m"
      done <<<"$matches"
      echo "use the full label or distinguish by repo."
    } >&2
    return 1
  fi
  printf '%s' "$matches" | head -n 1
}

local_runner_action() {
  local action="$1" input="$2"
  local name
  name=$(_resolve_runner_label "$input") || return 1
  validate_runner_name "$name" || return 1
  local os
  os=$(detect_os)
  case "$os" in
    macos)
      local agents_dir="$HOME/Library/LaunchAgents"
      local plist="$agents_dir/${name}.plist"
      if [[ ! -f "$plist" ]]; then
        echo "error: no LaunchAgent at $plist" >&2
        echo "Run \`gh runner-status local\` to see installed runners." >&2
        return 1
      fi
      local uid target
      uid=$(id -u)
      target="gui/${uid}/${name}"
      case "$action" in
        start)
          launchctl bootstrap "gui/$(id -u)" "$plist" 2>&1 \
            | grep -v "service already loaded" || true
          echo "started: $name"
          ;;
        stop)
          launchctl bootout "$target" 2>&1 \
            | grep -v "Could not find specified service" || true
          echo "stopped: $name"
          ;;
        restart)
          launchctl bootout "$target" 2>/dev/null || true
          launchctl bootstrap "gui/$(id -u)" "$plist"
          echo "restarted: $name"
          ;;
      esac
      ;;
    linux)
      case "$action" in
        start)   systemctl --user start "$name" 2>/dev/null || sudo systemctl start "$name" ;;
        stop)    systemctl --user stop "$name" 2>/dev/null || sudo systemctl stop "$name" ;;
        restart) systemctl --user restart "$name" 2>/dev/null || sudo systemctl restart "$name" ;;
      esac
      echo "${action}ed: $name"
      ;;
    *)
      echo "error: local runner control not supported on this OS" >&2
      return 1
      ;;
  esac
}

local_runner_logs() {
  local input="$1"
  local name
  name=$(_resolve_runner_label "$input") || return 1
  validate_runner_name "$name" || return 1
  local os
  os=$(detect_os)
  case "$os" in
    macos)
      local logs_dir="$HOME/Library/Logs/${name}"
      if [[ ! -d "$logs_dir" ]]; then
        echo "error: no logs at $logs_dir" >&2
        return 1
      fi
      # Show last 50 lines from each log file
      for f in "$logs_dir"/*.log; do
        [[ -f "$f" ]] || continue
        echo "── $f ──"
        # Job names in here come from workflow files: no escape codes.
        tail -n 50 "$f" | LC_ALL=C tr -d '\000-\010\013-\037\177'
        echo
      done
      ;;
    linux)
      journalctl --user -u "$name" -n 100 --no-pager 2>/dev/null \
        || journalctl -u "$name" -n 100 --no-pager
      ;;
    *)
      echo "error: log retrieval not supported on this OS" >&2
      return 1
      ;;
  esac
}
