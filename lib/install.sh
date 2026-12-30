# shellcheck shell=bash
# Subcommands that install or update runners: setup, add, update.
# Part of gh-runner-status; sourced, not run.

cmd_setup() {
  local positional=("$@")
  # `setup OWNER/REPO [--name NAME] [--labels L1,L2] [--dir PATH]`
  # Zero-to-running runner installation. Mints token, downloads
  # tarball, extracts, configures, installs service with KeepAlive
  # patched in for crash recovery, starts it, verifies online.
  local repo="" runner_name="" labels="self-hosted" install_root="" yes=0
  local saw_repo=0
  # Copy the positional array without re-splitting so values
  # containing spaces (e.g. `--dir "/path with spaces"`) are
  # preserved as single elements.
  local _args=()
  if [[ ${#positional[@]} -gt 0 ]]; then
    _args=("${positional[@]}")
  fi
  local i=0 n=${#_args[@]}
  while (( i < n )); do
    local a="${_args[i]}"
    case "$a" in
      --name)
        i=$((i+1)); [[ $i -ge $n ]] && { echo "error: --name requires a value" >&2; return 2; }
        runner_name="${_args[i]}"; i=$((i+1)) ;;
      --labels)
        i=$((i+1)); [[ $i -ge $n ]] && { echo "error: --labels requires a value" >&2; return 2; }
        labels="${_args[i]}"; i=$((i+1)) ;;
      --dir)
        i=$((i+1)); [[ $i -ge $n ]] && { echo "error: --dir requires a value" >&2; return 2; }
        install_root="${_args[i]}"; i=$((i+1)) ;;
      --yes|-y) yes=1; i=$((i+1)) ;;
      --*)
        echo "error: unknown flag '$a' for setup" >&2
        echo "usage: setup OWNER/REPO [--name NAME] [--labels L1,L2] [--dir PATH] [-y]" >&2
        return 2 ;;
      *)
        if [[ $saw_repo -eq 1 ]]; then
          echo "error: setup accepts one OWNER/REPO (got extra: '$a')" >&2; return 2
        fi
        repo="$a"; saw_repo=1; i=$((i+1)) ;;
    esac
  done

  if [[ -z "$repo" ]]; then
    echo "error: setup requires OWNER/REPO" >&2
    echo "usage: setup OWNER/REPO [--name NAME] [--labels L1,L2] [--dir PATH] [-y]" >&2
    return 2
  fi
  validate_repo "$repo" || return 2

  [[ -z "$runner_name" ]] && runner_name=$(hostname -s 2>/dev/null || echo "runner-$$")
  validate_runner_name "actions.runner.${repo//\//-}.${runner_name}" || return 2
  [[ -z "$install_root" ]] && install_root="$HOME/.gh-runners/${repo//\//-}-${runner_name}"

  local os arch
  case "$(uname -s)" in
    Darwin) os="osx" ;;
    Linux)  os="linux" ;;
    *) echo "error: setup not supported on $(uname -s)" >&2; return 1 ;;
  esac
  case "$(uname -m)" in
    arm64|aarch64) arch="arm64" ;;
    x86_64)        arch="x64" ;;
    *) echo "error: setup not supported on $(uname -m)" >&2; return 1 ;;
  esac

  local latest
  latest=$(latest_runner_version)
  if [[ -z "$latest" ]]; then
    echo "error: could not determine latest runner version" >&2
    return 1
  fi

  cat <<EOF
Setting up self-hosted runner:
  Repo:         $repo
  Runner name:  $runner_name
  Labels:       $labels
  Install dir:  $install_root
  Version:      $latest
  Platform:     $os/$arch
EOF
  if [[ $yes -ne 1 && -t 0 ]]; then
    printf "Continue? [y/N] "
    local ans; read -r ans
    [[ "$ans" =~ ^[Yy] ]] || { echo "Aborted."; return 1; }
  fi

  local token_resp token
  if ! token_resp=$(gh api "repos/${repo}/actions/runners/registration-token" -X POST 2>&1); then
    echo "error: could not mint registration token: $token_resp" >&2; return 1
  fi
  token=$(jq -r '.token' <<<"$token_resp")
  [[ -z "$token" || "$token" == "null" ]] && { echo "error: empty token" >&2; return 1; }

  mkdir -p "$install_root" || { echo "error: could not create $install_root" >&2; return 1; }
  cd "$install_root" || return 1

  local tarname="actions-runner-${os}-${arch}-${latest}.tar.gz"

  echo "Downloading $tarname..."
  download_runner "$latest" "$tarname" "$tarname" || return 1

  echo "Extracting..."
  if ! tar -xzf "$tarname"; then
    echo "error: extraction failed" >&2; return 1
  fi
  rm -f "$tarname"

  echo "Configuring..."
  if ! ./config.sh \
      --url "https://github.com/${repo}" \
      --token "$token" \
      --name "$runner_name" \
      --labels "$labels" \
      --work _work \
      --unattended --replace; then
    echo "error: config.sh failed" >&2; return 1
  fi

  echo "Installing as service..."
  if ! ./svc.sh install; then
    echo "error: svc.sh install failed" >&2; return 1
  fi

  # Patch KeepAlive into the LaunchAgent so a crashed runner gets
  # restarted by launchd. GitHub's installer omits this; with it
  # off, a single Runner.Listener crash leaves you offline until
  # next manual `start`.
  local label="actions.runner.${repo//\//-}.${runner_name}"
  if [[ "$os" == "osx" ]]; then
    local plist="$HOME/Library/LaunchAgents/${label}.plist"
    if [[ -f "$plist" ]] && ! grep -q '<key>KeepAlive</key>' "$plist"; then
      echo "Adding KeepAlive to LaunchAgent for crash recovery..."
      # Insert <key>KeepAlive</key><true/> right before </dict>.
      # Make the temp file in the SAME directory as the plist so
      # the subsequent mv is a real atomic rename (would otherwise
      # be a copy+delete across filesystems and could leave a
      # partial write visible to launchd).
      local tmp
      tmp=$(mktemp "${plist}.XXXXXX") || tmp=""
      if [[ -n "$tmp" ]]; then
        if awk '/^[[:space:]]*<\/dict>$/ && !done { print "    <key>KeepAlive</key>"; print "    <true/>"; done=1 } { print }' \
             "$plist" >"$tmp"; then
          mv -f "$tmp" "$plist"
        else
          rm -f "$tmp"
        fi
      fi
      # Reload service so the change takes effect.
      ./svc.sh stop 2>/dev/null || true
    fi
  fi

  echo "Starting..."
  if ! ./svc.sh start; then
    echo "error: svc.sh start failed" >&2; return 1
  fi

  cd - >/dev/null

  # Add repo to local config.
  local cfg_file="${CONFIG_FILE:-$(config_path)}"
  mkdir -p "$(dirname "$cfg_file")"
  if [[ ! -f "$cfg_file" ]] || ! grep -qxF "$repo" "$cfg_file"; then
    echo "$repo" >> "$cfg_file"
    echo "Added $repo to $cfg_file"
  fi

  # Verify online via the API (poll up to 30s).
  echo "Verifying with GitHub..."
  local _i
  for _i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    local check_resp status_field
    check_resp=$(gh api "repos/${repo}/actions/runners" --paginate 2>/dev/null || echo "{}")
    status_field=$(jq -r --arg n "$runner_name" '.runners[]? | select(.name == $n) | .status' <<<"$check_resp")
    if [[ "$status_field" == "online" ]]; then
      echo "✓ Runner '$runner_name' is online and registered against $repo."
      return 0
    fi
    sleep 2
  done

  echo "⚠ Runner installed and started but did not appear online within 30s."
  echo "  Check: gh runner-status doctor"
  echo "         gh runner-status logs $runner_name"
  return 0
}

cmd_update() {
  local positional=("$@")
  # `update [--check] [NAME]` — show or apply a runner version
  # upgrade. Without --check, executes: stop, download, extract,
  # start. A runner that was stopped stays stopped. `--check` is non-destructive. With no NAME, prints a
  # fleet-wide outdated report.
  local check_only=0
  local target=""
  local saw_name=0
  for arg in ${positional[@]:+"${positional[@]}"}; do
    case "$arg" in
      --check) check_only=1 ;;
      --*)
        echo "error: unknown flag '$arg' for update" >&2
        echo "usage: update [--check] [RUNNER_NAME]" >&2
        return 2 ;;
      *)
        if [[ $saw_name -eq 1 ]]; then
          echo "error: update accepts at most one runner name (got extra: '$arg')" >&2
          return 2
        fi
        target="$arg"
        saw_name=1
        ;;
    esac
  done

  if [[ -z "$target" ]]; then
    # No name → check ALL local runners
    local raw rc
    raw=$(list_local_runners 2>&1)
    rc=$?
    if [[ $rc -ne 0 ]]; then echo "$raw" >&2; return $rc; fi
    local any_outdated=0
    local latest
    latest=$(latest_runner_version)
    echo "Checking ${latest:+latest=$latest, }installed runners:"
    echo
    while IFS= read -r r; do
      [[ -z "$r" ]] && continue
      local v vs
      v=$(local_runner_version "$r")
      vs=$(runner_version_status "$v")
      local marker=""
      case "$vs" in
        outdated) marker="⚠ outdated"; any_outdated=1 ;;
        ok)       marker="✓ up-to-date" ;;
        *)        marker="? unknown" ;;
      esac
      printf '  %-50s  %-10s  %s\n' "$r" "${v:-?}" "$marker"
    done <<<"$raw"
    echo
    if [[ $any_outdated -eq 1 ]]; then
      echo "To upgrade an outdated runner: gh runner-status update <name>"
      return 0
    fi
    return 0
  fi

  local label
  label=$(_resolve_runner_label "$target") || return $?
  validate_runner_name "$label" || return 1
  local install_dir current latest
  install_dir=$(local_runner_install_dir "$label")
  [[ -z "$install_dir" ]] && {
    echo "error: cannot find install dir for $label" >&2
    return 1
  }
  current=$(local_runner_version "$label")
  latest=$(latest_runner_version)
  if [[ -z "$latest" ]]; then
    echo "error: could not determine latest runner version (network?)" >&2
    return 1
  fi
  if [[ "$(runner_version_status "$current")" == "ok" ]]; then
    echo "$label is already at $current (latest)."
    return 0
  fi

  echo "Upgrade plan for $label:"
  echo "  Install dir:  $install_dir"
  echo "  Current:      ${current:-?}"
  echo "  Latest:       $latest"

  if [[ $check_only -eq 1 ]]; then
    echo "(--check) skipping execution. Drop --check to apply."
    return 0
  fi

  # Detect platform for tarball naming.
  local os arch tarname
  case "$(uname -s)" in
    Darwin) os="osx" ;;
    Linux)  os="linux" ;;
    *) echo "error: update not supported on $(uname -s)" >&2; return 1 ;;
  esac
  case "$(uname -m)" in
    arm64|aarch64) arch="arm64" ;;
    x86_64)        arch="x64" ;;
    *) echo "error: update not supported on $(uname -m)" >&2; return 1 ;;
  esac
  tarname="actions-runner-${os}-${arch}-${latest}.tar.gz"

  echo
  local was_running=0
  [[ -n "$(local_runner_pid "$label")" ]] && was_running=1
  if [[ $was_running -eq 1 ]]; then
    echo "Stopping $label..."
    if ! local_runner_action stop "$label"; then
      echo "error: failed to stop $label; aborting upgrade." >&2
      return 1
    fi
  fi
  # Wait briefly for the agent to actually exit (launchctl bootout
  # is asynchronous). 10x 200ms = 2s max, then we abort if the
  # PID is still alive — better to fail loudly than rip files out
  # from under a running process.
  local i still_running=0
  for i in 1 2 3 4 5 6 7 8 9 10; do
    if [[ -z "$(local_runner_pid "$label")" ]]; then
      still_running=0
      break
    fi
    still_running=1
    sleep 0.2
  done
  if [[ $still_running -eq 1 ]]; then
    echo "error: $label is still running after stop; aborting upgrade." >&2
    return 1
  fi

  local tmpdir
  tmpdir=$(mktemp -d)
  echo "Downloading $tarname..."
  if ! download_runner "$latest" "$tarname" "$tmpdir/runner.tgz"; then
    rm -rf "$tmpdir"
    # Try to restart so we don't leave the runner stopped.
    if [[ $was_running -eq 1 ]]; then
      echo "Attempting to restart $label..."
      local_runner_action start "$label" >&2 || true
    fi
    return 1
  fi

  echo "Extracting into $install_dir..."
  if ! tar -xzf "$tmpdir/runner.tgz" -C "$install_dir"; then
    echo "error: extraction failed; runner may be in inconsistent state." >&2
    rm -rf "$tmpdir"
    # Best-effort restart so the user has a chance of recovering.
    if [[ $was_running -eq 1 ]]; then
      echo "Attempting to restart $label..."
      local_runner_action start "$label" >&2 || true
    fi
    return 1
  fi
  rm -rf "$tmpdir"

  if [[ $was_running -eq 0 ]]; then
    echo "Updated $label to $latest. It was stopped, so it stays stopped."
    return 0
  fi
  echo "Starting $label..."
  if ! local_runner_action start "$label"; then
    echo "error: extraction succeeded but failed to start $label." >&2
    echo "Runner is now upgraded but stopped. Try \`gh runner-status start $label\` manually." >&2
    return 1
  fi

  echo "Updated $label to $latest."
}

cmd_add() {
  local positional=("$@")
  # `add OWNER/REPO [NAME] [LABELS]` — generates a registration token,
  # appends the repo to the config file, prints the exact commands to
  # paste on the target machine. Doesn't auto-install (downloading +
  # extracting + configuring + service install is platform-specific
  # and would require sudo on Linux).
  if [[ ${#positional[@]} -lt 1 ]]; then
    echo "error: add requires owner/repo" >&2
    echo "usage: add OWNER/REPO [RUNNER_NAME] [LABELS]" >&2
    return 2
  fi
  local repo="${positional[0]}"
  validate_repo "$repo" || return 2
  local runner_name="${positional[1]:-$(hostname -s 2>/dev/null || echo runner-$RANDOM)}"
  local labels="${positional[2]:-self-hosted}"

  local token_resp
  if ! token_resp=$(gh api "repos/${repo}/actions/runners/registration-token" -X POST 2>&1); then
    echo "error: could not get registration token: $token_resp" >&2
    return 1
  fi
  local token
  token=$(jq -r '.token' <<<"$token_resp")
  if [[ -z "$token" || "$token" == "null" ]]; then
    echo "error: registration-token API returned no token" >&2
    return 1
  fi

  local cfg_file="${CONFIG_FILE:-$(config_path)}"
  mkdir -p "$(dirname "$cfg_file")"
  if [[ -f "$cfg_file" ]] && grep -qxF "$repo" "$cfg_file" 2>/dev/null; then
    : # already in config
  else
    echo "$repo" >> "$cfg_file"
    echo "added $repo to $cfg_file"
  fi

  cat <<EOF

Registration token (valid ~1 hour):
  $token

To install on the target machine, run these commands there:

  # 1. Download + extract latest runner
  mkdir actions-runner && cd actions-runner
  RUNNER_VERSION=\$(curl -s https://api.github.com/repos/actions/runner/releases/latest | jq -r .tag_name | sed 's/^v//')
  OS_LABEL=\$(uname -s | tr '[:upper:]' '[:lower:]'); [[ "\$OS_LABEL" == "darwin" ]] && OS_LABEL="osx"
  ARCH=\$(uname -m); [[ "\$ARCH" == "arm64" || "\$ARCH" == "aarch64" ]] && ARCH="arm64" || ARCH="x64"
  curl -sL "https://github.com/actions/runner/releases/download/v\${RUNNER_VERSION}/actions-runner-\${OS_LABEL}-\${ARCH}-\${RUNNER_VERSION}.tar.gz" | tar xz

  # 2. Register against the repo
  ./config.sh \\
      --url https://github.com/${repo} \\
      --token ${token} \\
      --name ${runner_name} \\
      --labels ${labels} \\
      --work _work \\
      --unattended --replace

  # 3. Install + start as a service (macOS LaunchAgent / Linux systemd)
  ./svc.sh install
  ./svc.sh start

After it's running, this CLI will pick it up automatically: \`gh runner-status\` should show it as 'online'.
EOF
}
