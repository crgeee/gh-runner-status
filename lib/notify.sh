# shellcheck shell=bash
# Telegram alerts.
# Part of gh-runner-status; sourced, not run.

# ---------------------------------------------------------------------------
# Notify: send Telegram alert on offline/errored runners
# ---------------------------------------------------------------------------

telegram_send() {
  local message="$1"
  # Strip CR (Windows-edited config) which would corrupt the URL.
  local token="${TELEGRAM_BOT_TOKEN%$'\r'}"
  local chat="${TELEGRAM_CHAT_ID%$'\r'}"
  if [[ -z "$token" || -z "$chat" ]]; then
    echo "error: TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID required" >&2
    echo "set them in env or $(config_dir)/telegram" >&2
    return 1
  fi

  # Both go into a curl config, where a quote would end the string.
  if [[ ! "$token" =~ ^[A-Za-z0-9:_-]+$ || ! "$chat" =~ ^[A-Za-z0-9@_-]+$ ]]; then
    echo "error: TELEGRAM_BOT_TOKEN or TELEGRAM_CHAT_ID has unexpected characters" >&2
    return 1
  fi

  # Write the message to a temp file and pass via `data-urlencode = "text@FILE"`.
  # curl reads the file's contents and url-encodes them — handles arbitrary
  # newlines, quotes, and backslashes that would otherwise break the
  # line-oriented config syntax. Token still lands via stdin (--config -),
  # not argv, so `ps auxe` can't see it.
  local msg_file
  msg_file=$(mktemp)
  # Trap-local cleanup; don't disturb the script-level EXIT trap that
  # cleans up tmpdir.
  printf '%s' "$message" >"$msg_file"

  local http
  http=$(curl -sS -X POST --config - -o /dev/null -w '%{http_code}' <<EOF
url = "https://api.telegram.org/bot${token}/sendMessage"
data-urlencode = "chat_id=${chat}"
data-urlencode = "text@${msg_file}"
data-urlencode = "disable_notification=false"
EOF
)
  rm -f "$msg_file"
  [[ "$http" == "200" ]]
}

run_notify() {
  local repos=("$@")
  local rows
  rows=$(collect_remote_runners "${repos[@]}")
  local threshold="${NOTIFY_THRESHOLD:-1}"

  # Count separately so "all repos errored" doesn't masquerade as healthy.
  local counts
  counts=$(jq -rs '
    {
      total:    length,
      offline: ([.[] | select(.status == "offline")] | length),
      err:     ([.[] | select(has("error"))] | length)
    } | "\(.total) \(.offline) \(.err)"
  ' <<<"$rows" 2>/dev/null || echo "0 0 0")
  local total offline_count error_count
  read -r total offline_count error_count <<<"$counts"
  local bad_count=$(( offline_count + error_count ))

  # Edge case: every repo errored (bad token / network down). Always
  # alert regardless of threshold — silent failure is the worst outcome.
  # fetch_runners emits one {repo, error} object per failed repo, so
  # error_count == #repos AND offline_count == 0 means total failure.
  local total_repo_failure=0
  if [[ $error_count -ge ${#repos[@]} && $offline_count -eq 0 ]]; then
    total_repo_failure=1
  fi

  if [[ $total_repo_failure -eq 0 && $bad_count -lt $threshold ]]; then
    local online_count=$(( total - offline_count - error_count ))
    echo "ok: $online_count runner(s) online across ${#repos[@]} repo(s)"
    return 0
  fi

  local detail
  detail=$(jq -rs '
    [.[] | select(.status == "offline" or has("error"))]
    | map("• \(.repo) / \(.name // "?") — \(.error // .status)")
    | .[]
  ' <<<"$rows")

  local short_host
  short_host=${HOSTNAME%%.*}
  [[ -z "$short_host" ]] && short_host=$(hostname 2>/dev/null || echo "unknown")

  local headline
  if [[ $total_repo_failure -eq 1 ]]; then
    headline="🚨 gh-runner-status: ALL repo lookups failed"
  else
    headline="🚨 gh-runner-status: ${bad_count} runner(s) need attention"
  fi

  local online_count=$(( total - offline_count - error_count ))
  local message
  message="${headline}
Host: ${short_host}
Online: ${online_count}/${total}; Offline: ${offline_count}; Errored: ${error_count}

${detail}"

  echo "$message"
  echo "---"
  if telegram_send "$message"; then
    echo "alert sent to Telegram"
  else
    echo "error: telegram_send failed (HTTP non-200)" >&2
    return 1
  fi
}
