# shellcheck shell=bash
# One function per subcommand, and the dispatcher.
# Part of gh-runner-status; sourced, not run.

cmd_list() {
  local positional=("$@")
  local repos=()
  if [[ ${#positional[@]} -gt 0 ]]; then
    for arg in "${positional[@]}"; do
      while IFS= read -r r; do
        [[ -n "$r" ]] && repos+=("$r")
      done < <(tr ',' '\n' <<<"$arg")
    done
  else
    while IFS= read -r r; do
      [[ -n "$r" ]] && repos+=("$r")
    done < <(read_config "${CONFIG_FILE:-$(config_path)}" 2>&1) || return 1
  fi

  if [[ ${#repos[@]} -eq 0 ]]; then
    echo "error: no repos (pass as args or populate ${CONFIG_FILE:-$(config_path)})" >&2
    return 1
  fi

  local rows
  rows=$(collect_remote_runners "${repos[@]}") || return 1

  if [[ "${JSON_OUTPUT:-0}" -eq 1 ]]; then
    if [[ -z "$rows" ]]; then echo "[]"; else jq -s '.' <<<"$rows"; fi
  else
    render_table "$rows"
  fi
}

cmd_local() {
  if [[ "${JSON_OUTPUT:-0}" -eq 1 ]]; then
    # JSON: include tree-summed metrics too for scripting/automation
    local first=1
    echo "["
    while IFS= read -r r; do
      [[ -z "$r" ]] && continue
      local pid metrics etime cpu rss jobs
      pid=$(local_runner_pid "$r")
      metrics=$(local_runner_metrics_for_pid "$pid")
      IFS='|' read -r etime cpu rss jobs <<<"$metrics"
      [[ $first -eq 0 ]] && echo ","
      first=0
      jq -nc --arg name "$r" --arg pid "${pid:-}" --arg etime "${etime:-}" \
             --arg cpu "${cpu:-}" --arg rss_kb "${rss:-}" --arg jobs "${jobs:-0}" \
        'def opt: if . == "" then null else . end;
         {name: $name, pid: ($pid | opt), running: ($pid != ""),
          etime: ($etime | opt),
          cpu_pct: ($cpu | tonumber? // null),
          rss_kb: ($rss_kb | tonumber? // null),
          jobs_active: ($jobs | tonumber? // 0)}'
    done < <(list_local_runners)
    echo "]"
  else
    # Capture list_local_runners output AND its exit code so we can
    # distinguish "no runners installed" (exit 0, empty output) from
    # "this OS isn't supported" (exit 1) instead of conflating them
    # under a misleading "(no local runners found)" hint.
    local raw rc
    raw=$(list_local_runners 2>&1)
    rc=$?
    if [[ $rc -ne 0 ]]; then
      echo "$raw" >&2
      return $rc
    fi

    local rows=()
    while IFS= read -r r; do
      [[ -z "$r" ]] && continue
      local pid metrics etime cpu rss jobs state etime_pretty rss_pretty cpu_pretty jobs_pretty
      pid=$(local_runner_pid "$r")
      if [[ -n "$pid" ]]; then
        state="running"
        metrics=$(local_runner_metrics_for_pid "$pid")
        IFS='|' read -r etime cpu rss jobs <<<"$metrics"
        etime_pretty=$(fmt_etime "${etime:-}")
        rss_pretty=$(fmt_rss "${rss:-}")
        cpu_pretty="${cpu:--}%"
        jobs_pretty="${jobs:-0}"
      else
        state="stopped"; pid="-"; etime_pretty="-"; rss_pretty="-"; cpu_pretty="-"; jobs_pretty="-"
      fi
      rows+=("$state|$r|${pid}|$etime_pretty|$cpu_pretty|$rss_pretty|$jobs_pretty")
    done <<<"$raw"

    if [[ ${#rows[@]} -eq 0 ]]; then
      echo "(no local runners found)"
      return 0
    fi

    local color_enabled=0
    [[ -t 1 ]] && color_enabled=1
    printf '%s\n' "${rows[@]}" | awk -F'|' -v color="$color_enabled" '
      BEGIN { wn=4; wp=3; wu=6; wc=4; wm=4; wj=4 }
      { lines[NR]=$0
        if (length($2) > wn) wn = length($2)
        if (length($3) > wp) wp = length($3)
        if (length($4) > wu) wu = length($4)
        if (length($5) > wc) wc = length($5)
        if (length($6) > wm) wm = length($6)
        if (length($7) > wj) wj = length($7) }
      END {
        printf "  %-*s  %-*s  %-*s  %-*s  %-*s  %-*s\n", \
          wn, "NAME", wp, "PID", wu, "UPTIME", wc, "CPU", wm, "MEM", wj, "JOBS"
        tot = 4 + wn + wp + wu + wc + wm + wj + 10
        for (i=0;i<tot;i++) printf "-"
        printf "\n"
        for (i=1; i<=NR; i++) {
          split(lines[i], f, "|")
          icon = (f[1]=="running") ? "✓" : "✗"
          c = ""; r = ""
          if (color) { r = "\033[0m"; c = (f[1]=="running") ? "\033[32m" : "\033[31m" }
          printf "%s%s%s %-*s  %-*s  %-*s  %-*s  %-*s  %-*s\n", \
            c, icon, r, wn, f[2], wp, f[3], wu, f[4], wc, f[5], wm, f[6], wj, f[7]
        }
      }'
  fi
}

cmd_control() {
  local subcommand="$1"; shift
  local positional=("$@")
  if [[ ${#positional[@]} -ne 1 ]]; then
    echo "error: $subcommand requires exactly one runner name" >&2
    echo "use \`local\` to list installed runners" >&2
    return 2
  fi
  local_runner_action "$subcommand" "${positional[0]}"
}

cmd_logs() {
  local positional=("$@")
  if [[ ${#positional[@]} -ne 1 ]]; then
    echo "error: logs requires exactly one runner name" >&2
    return 2
  fi
  local_runner_logs "${positional[0]}"
}

cmd_stats() {
  # Aggregate fleet stats from the API + local-process metrics.
  # Useful "is the fleet healthy at a glance" view distinct from the
  # per-runner status table. Uses read_config_optional so missing
  # config returns a clean error instead of `exit 1`-ing the REPL.
  local repos=()
  while IFS= read -r r; do
    [[ -n "$r" ]] && repos+=("$r")
  done < <(read_config_optional "${CONFIG_FILE:-$(config_path)}")
  if [[ ${#repos[@]} -eq 0 ]]; then
    echo "no repos configured (run \`add OWNER/REPO\` first)" >&2
    return 1
  fi

  local rows
  rows=$(collect_remote_runners "${repos[@]}") || return 1
  if [[ -z "$rows" ]]; then
    echo "(no runners found)"
    return 0
  fi

  # Compute aggregates in one jq pass.
  local agg
  agg=$(jq -rs '
    {
      total:    length,
      online:   ([.[] | select(.status == "online")]  | length),
      offline:  ([.[] | select(.status == "offline")] | length),
      err:      ([.[] | select(has("error"))]         | length),
      busy:     ([.[] | select(.busy == true)]        | length),
      idle:     ([.[] | select(.status == "online" and .busy == false)] | length),
      total_cpu: ([.[] | select(.cpu_pct != null) | .cpu_pct] | add // 0),
      total_mem: ([.[] | select(.rss_kb != null)  | .rss_kb]  | add // 0),
      local_count: ([.[] | select(.local == true)] | length),
      repos: ([.[] | .repo] | unique | length),
      oses:  ([.[] | .os // "unknown"] | group_by(.) | map({os: .[0], count: length})),
      top_labels: ([.[] | .labels // [] | .[]] | group_by(.) | map({label: .[0], count: length}) | sort_by(.count) | reverse | .[:5])
    }
  ' <<<"$rows")

  if [[ "${JSON_OUTPUT:-0}" -eq 1 ]]; then
    echo "$agg"
    return 0
  fi

  local total online offline err busy idle total_cpu total_mem local_count repos_count
  total=$(jq -r '.total' <<<"$agg")
  online=$(jq -r '.online' <<<"$agg")
  offline=$(jq -r '.offline' <<<"$agg")
  err=$(jq -r '.err' <<<"$agg")
  busy=$(jq -r '.busy' <<<"$agg")
  idle=$(jq -r '.idle' <<<"$agg")
  total_cpu=$(jq -r '.total_cpu' <<<"$agg")
  total_mem=$(jq -r '.total_mem' <<<"$agg")
  local_count=$(jq -r '.local_count' <<<"$agg")
  repos_count=$(jq -r '.repos' <<<"$agg")
  local total_mem_pretty
  total_mem_pretty=$(fmt_rss "${total_mem:-0}")

  local has_color=0
  [[ -t 1 ]] && has_color=1

  if [[ $has_color -eq 1 ]]; then
    printf '\033[1;36m▸ Fleet stats\033[0m \033[2m(%d repos)\033[0m\n\n' "$repos_count"
    printf '  \033[2mTotal runners      \033[0m %d\n' "$total"
    printf '  \033[2mOnline / Offline   \033[0m \033[32m%d\033[0m / \033[31m%d\033[0m\n' "$online" "$offline"
    [[ "$err" -gt 0 ]] && printf '  \033[2mErrored repos      \033[0m \033[33m%d\033[0m\n' "$err"
    printf '  \033[2mBusy / Idle        \033[0m %d / %d\n' "$busy" "$idle"
    printf '  \033[2mLocal (this host)  \033[0m %d (%s combined memory, %.1f%% CPU)\n' \
      "$local_count" "$total_mem_pretty" "$total_cpu"
  else
    printf 'Fleet stats (%d repos)\n\n' "$repos_count"
    printf '  Total runners     %d\n' "$total"
    printf '  Online / Offline  %d / %d\n' "$online" "$offline"
    [[ "$err" -gt 0 ]] && printf '  Errored repos     %d\n' "$err"
    printf '  Busy / Idle       %d / %d\n' "$busy" "$idle"
    printf '  Local (this host) %d (%s combined memory, %.1f%% CPU)\n' \
      "$local_count" "$total_mem_pretty" "$total_cpu"
  fi
  echo
  echo "Top labels:"
  jq -r '.top_labels[] | "  \(.count)x \(.label)"' <<<"$agg"
  echo
  echo "By OS:"
  jq -r '.oses[] | "  \(.count)x \(.os)"' <<<"$agg"
}

cmd_theme() {
  local positional=("$@")
  # `theme [dark|light|neon|next]` — show or set the persistent
  # theme. Settings file lives at $XDG_CONFIG_HOME/gh-runner-status/
  # settings (defaults to ~/.config/gh-runner-status/settings).
  if [[ ${#positional[@]} -eq 0 ]]; then
    echo "current: ${GH_RUNNER_STATUS_THEME:-dark}"
    echo "available: dark, light, neon"
    echo "usage: gh runner-status theme dark|light|neon|next"
    return 0
  fi
  local target="${positional[0]}"
  if [[ "$target" == "next" ]]; then
    case "${GH_RUNNER_STATUS_THEME:-dark}" in
      dark)  target="neon" ;;
      neon)  target="light" ;;
      light) target="dark" ;;
      *)     target="dark" ;;
    esac
  fi
  case "$target" in
    dark|light|neon) ;;
    *)
      echo "error: theme must be one of: dark, light, neon, next" >&2
      return 2 ;;
  esac
  if ! _save_setting theme "$target"; then
    echo "error: failed to write settings file at $(_settings_path)" >&2
    return 1
  fi
  echo "theme set to: $target"
  echo "(takes effect on next \`gh runner-status\` invocation)"
}

cmd_info() {
  local positional=("$@")
  # `info NAME` — detailed view of one runner. Combines API data
  # (status, busy, labels) with local introspection (PID, uptime,
  # CPU, MEM, version, install dir).
  if [[ ${#positional[@]} -ne 1 ]]; then
    echo "error: info requires exactly one runner name" >&2
    return 2
  fi
  local target="${positional[0]}"
  local label
  label=$(_resolve_runner_label "$target") || return $?
  validate_runner_name "$label" || return 1
  local short_name="${label##*.}"
  local pid version v_status install_dir
  pid=$(local_runner_pid "$label")
  install_dir=$(local_runner_install_dir "$label")
  version=$(local_runner_version "$label")
  v_status=$(runner_version_status "$version")
  local latest
  latest=$(latest_runner_version)

  echo "Runner: $short_name"
  echo "  Label:        $label"
  echo "  Install dir:  ${install_dir:-?}"
  echo "  PID:          ${pid:--}"
  if [[ -n "$pid" ]]; then
    local metrics etime cpu rss jobs
    metrics=$(local_runner_metrics_for_pid "$pid")
    IFS='|' read -r etime cpu rss jobs <<<"$metrics"
    echo "  Uptime:       $(fmt_etime "${etime:-}")"
    echo "  CPU:          ${cpu:--}%"
    echo "  Memory:       $(fmt_rss "${rss:-}")"
    echo "  Active jobs:  ${jobs:-0}"
  fi
  echo "  Version:      ${version:-?} ($v_status)"
  [[ -n "$latest" ]] && echo "  Latest:       $latest"
}

cmd_remove() {
  local positional=("$@")
  remove_runner ${positional[@]:+"${positional[@]}"} || return $?
}

cmd_last_used() {
  local positional=("$@")
  # `last-used [REPOS...]` — backfill last-used times, then list.
  local repos=()
  if [[ ${#positional[@]} -gt 0 ]]; then
    repos=("${positional[@]}")
  else
    while IFS= read -r r; do
      [[ -n "$r" ]] && repos+=("$r")
    done < <(read_config_optional "${CONFIG_FILE:-$(config_path)}")
  fi
  if [[ ${#repos[@]} -eq 0 ]]; then
    echo "error: no repos given for last-used" >&2
    return 1
  fi
  local repo
  for repo in "${repos[@]}"; do
    validate_repo "$repo" || return 2
  done
  echo "checking recent workflow runs..." >&2
  for repo in "${repos[@]}"; do scan_last_used "$repo"; done
  dispatch_subcommand list "${repos[@]}"
}

cmd_watch() {
  local positional=("$@")
  # `watch [SECONDS] [REPOS...]` — same active dashboard as bare
  # `gh runner-status`, with a custom refresh interval and an
  # optional repo subset. Single-key controls (q/r/c/a/h) work in
  # both TTY and the non-TTY fallback (no key handling there).
  local interval="${WATCH_INTERVAL:-30}"
  if [[ "${positional[0]:-}" =~ ^[0-9]+$ ]]; then
    interval="${positional[0]}"
    positional=("${positional[@]:1}")
  fi
  if [[ ! -t 0 || ! -t 1 ]]; then
    # Non-TTY (cron, piped): print-and-sleep loop. Repo args
    # forward to `list` if given.
    while true; do
      dispatch_subcommand list ${positional[@]:+"${positional[@]}"} || true
      sleep "$interval"
      echo
    done
  else
    # TTY: enter the dashboard loop. The dashboard always reads
    # repos from CONFIG_FILE (passing repos to `list` via the
    # dashboard isn't wired through render_dashboard yet — would
    # require threading the args through; left as a follow-up).
    # If the caller passed explicit repos, hint that they're
    # currently filtered out.
    if [[ ${#positional[@]} -gt 0 ]]; then
      # shellcheck disable=SC2016 # backticks are intentional literal text in the user-facing hint
      printf '\033[33m(note: `watch SECONDS REPOS...` repo filter not yet supported in TTY dashboard;\n showing all configured repos. Use `gh runner-status owner/repo` for one-off filtering.)\033[0m\n' >&2
      sleep 2
    fi
    dashboard_loop "$interval"
  fi
}

cmd_notify() {
  local positional=("$@")
  load_telegram_config
  command -v curl >/dev/null 2>&1 || {
    echo "error: 'curl' is required for notify" >&2
    return 2
  }
  local repos=()
  if [[ ${#positional[@]} -gt 0 ]]; then
    for arg in "${positional[@]}"; do
      while IFS= read -r r; do
        [[ -n "$r" ]] && repos+=("$r")
      done < <(tr ',' '\n' <<<"$arg")
    done
  else
    while IFS= read -r r; do
      [[ -n "$r" ]] && repos+=("$r")
    done < <(read_config "${CONFIG_FILE:-$(config_path)}" 2>&1) || return 1
  fi

  if [[ ${#repos[@]} -eq 0 ]]; then
    echo "error: no repos given for notify" >&2
    return 1
  fi

  run_notify "${repos[@]}"
}

# ---------------------------------------------------------------------------
# Subcommand dispatch — shared between one-shot CLI and interactive REPL
# ---------------------------------------------------------------------------

# Args: <subcommand> [positional...]. Reads CONFIG_FILE, JSON_OUTPUT,
# NOTIFY_THRESHOLD from the environment. Returns 0 on success, 1 on
# user error, 2 on bad args. Never calls exit; the REPL needs to
# survive errors.
dispatch_subcommand() {
  local subcommand="$1"; shift

  case "$subcommand" in
    list|status) cmd_list "$@" ;;
    local) cmd_local "$@" ;;
    start|stop|restart) cmd_control "$subcommand" "$@" ;;
    logs) cmd_logs "$@" ;;
    stats) cmd_stats "$@" ;;
    theme) cmd_theme "$@" ;;
    setup) cmd_setup "$@" ;;
    info) cmd_info "$@" ;;
    update) cmd_update "$@" ;;
    doctor) cmd_doctor "$@" ;;
    add) cmd_add "$@" ;;
    remove) cmd_remove "$@" ;;
    last-used) cmd_last_used "$@" ;;
    watch) cmd_watch "$@" ;;
    notify) cmd_notify "$@" ;;
    *)
      echo "error: unknown command '$subcommand'" >&2
      echo "type /help for available commands" >&2
      return 2
      ;;
  esac
}
