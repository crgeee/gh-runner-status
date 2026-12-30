# shellcheck shell=bash
# The doctor subcommand.
# Part of gh-runner-status; sourced, not run.

cmd_doctor() {
  # Health check for the local fleet AND host-level reboot/sleep
  # resilience. Catches the "did the machine reboot and now nothing
  # auto-started?" class of problems before they bite.
  local issues=0
  local raw rc
  raw=$(list_local_runners 2>&1)
  rc=$?
  if [[ $rc -ne 0 ]]; then echo "$raw" >&2; return $rc; fi
  local latest
  latest=$(latest_runner_version)
  echo "Health check (latest runner version: ${latest:-?})"
  echo

  # ── Per-runner checks ───────────────────────────────────────
  while IFS= read -r r; do
    [[ -z "$r" ]] && continue
    local pid version v_status install_dir
    pid=$(local_runner_pid "$r")
    install_dir=$(local_runner_install_dir "$r")
    version=$(local_runner_version "$r")
    v_status=$(runner_version_status "$version")

    local row_issues=()
    [[ -z "$pid" ]] && row_issues+=("not running")
    [[ -z "$install_dir" ]] && row_issues+=("install dir not found")
    [[ "$v_status" == "outdated" ]] && row_issues+=("outdated ($version, latest $latest)")

    # KeepAlive check — without it, a crashed Runner.Listener
    # stays dead until manual intervention. macOS-specific.
    if [[ "$(detect_os)" == "macos" ]]; then
      local plist="$HOME/Library/LaunchAgents/${r}.plist"
      if [[ -f "$plist" ]] && ! grep -q '<key>KeepAlive</key>' "$plist"; then
        row_issues+=("LaunchAgent missing KeepAlive — runner won't auto-restart on crash")
      fi
    fi

    if [[ ${#row_issues[@]} -eq 0 ]]; then
      printf '  ✓ %s\n' "$r"
    else
      issues=$(( issues + ${#row_issues[@]} ))
      printf '  ✗ %s\n' "$r"
      for issue in "${row_issues[@]}"; do
        printf '      - %s\n' "$issue"
      done
    fi
  done <<<"$raw"

  # ── Host-level resilience ──────────────────────────────────
  echo
  echo "Host resilience:"
  if [[ "$(detect_os)" == "macos" ]]; then
    # macOS LaunchAgents only fire on user login. Without auto-login
    # enabled, a headless reboot leaves every runner offline until
    # someone physically logs in.
    local autologin
    autologin=$(defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser 2>/dev/null || echo "")
    if [[ -z "$autologin" ]]; then
      printf '  ✗ auto-login not enabled — runners will NOT auto-start after reboot\n'
      printf '      fix: System Settings → Users & Groups → Login Options → Automatic login\n'
      issues=$(( issues + 1 ))
    else
      printf '  ✓ auto-login enabled for user %s (survives reboot)\n' "$autologin"
    fi

    # pmset sleep — if the mac sleeps, all runners stop responding.
    local sleep_min
    sleep_min=$(pmset -g 2>/dev/null | awk '/^[[:space:]]*sleep[[:space:]]/ {print $2}')
    if [[ -n "$sleep_min" && "$sleep_min" != "0" ]]; then
      printf '  ✗ system sleep is %s min — runners will go offline when the mac sleeps\n' "$sleep_min"
      printf '      fix: sudo pmset -a sleep 0\n'
      issues=$(( issues + 1 ))
    else
      printf '  ✓ system sleep disabled (sleep=0)\n'
    fi
  elif [[ "$(detect_os)" == "linux" ]]; then
    # systemd Restart= matters the same way KeepAlive does on
    # macOS — without it, a crashed runner stays down. systemctl
    # show doesn't expand globs, so we have to enumerate units
    # first and check each one.
    local units unit r
    units=$( {
      systemctl --user list-units --type=service --all --no-legend 'actions.runner.*' 2>/dev/null || true
      systemctl list-units --type=service --all --no-legend 'actions.runner.*' 2>/dev/null || true
    } | awk '{print $1}' | sort -u )
    while IFS= read -r unit; do
      [[ -z "$unit" ]] && continue
      r=$(systemctl --user show -P Restart "$unit" 2>/dev/null \
          || systemctl show -P Restart "$unit" 2>/dev/null || true)
      if [[ -z "$r" || "$r" == "no" ]]; then
        printf '  ⚠ %s has Restart=%s — crashes will not auto-recover\n' "$unit" "${r:-no}"
        printf '      fix: edit the unit and add Restart=always (or on-failure)\n'
        issues=$(( issues + 1 ))
      fi
    done <<<"$units"
  fi

  echo
  if [[ $issues -eq 0 ]]; then
    echo "All checks passed. Fleet is healthy and resilient."
    return 0
  else
    echo "$issues issue(s) found."
    echo "Tip: gh runner-status update [<name>]   to upgrade outdated runners"
    echo "     gh runner-status start <name>     to start stopped runners"
    echo "     gh runner-status setup OWNER/REPO to install a new runner"
    return 1
  fi
}
