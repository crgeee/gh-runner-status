#!/usr/bin/env bash
# Runs the real dashboard on made-up runners. Nothing here touches
# GitHub, your runners, or your config. Try it:  bash docs/demo.sh
# docs/make-images.py drives this to produce the README images.
set -euo pipefail

export XDG_CONFIG_HOME XDG_CACHE_HOME
DEMO_DIR=$(mktemp -d)
XDG_CONFIG_HOME="$DEMO_DIR/config"
XDG_CACHE_HOME="$DEMO_DIR/cache"
export GH_RUNNER_STATUS_NO_MAIN=1 GH_RUNNER_STATUS_TICK="${GH_RUNNER_STATUS_TICK:-1}"
# shellcheck disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/../gh-runner-status"
trap '_on_exit; rm -rf "$DEMO_DIR"' EXIT
HOSTNAME=studio
VERSION="${DEMO_VERSION:-$VERSION}"
CONFIG_FILE="$DEMO_DIR/repos"
echo acme-corp/api >"$CONFIG_FILE"

gh() { return 1; }
count_queued_runs() { echo 2; }
host_load_avg() { echo "4.12 3.80 3.55"; }
local_runner_action() { :; }
local_runner_pid() { echo 1; }
local_runner_logs() { echo "Listening for Jobs"; }
cmd_update() { echo "Updated to 2.340.0 (demo; nothing was changed)"; }
remove_runner() {
  echo "This unregisters $2 (offline) from $1."
  echo "It isn't installed on this machine, so any service on its own host stays there."
  printf 'Type the runner name to confirm: '
  IFS= read -r _
  echo "cancelled; nothing was changed (demo)"
}

collect_base_rows() {
  local now; now=$(date +%s)
  jq -cn --argjson now "$now" '
    def r($repo; $name; $host; $status; $labels; $more):
      {repo: "acme-corp/\($repo)", name: $name, host: $host, status: $status,
       busy: false, labels: $labels} + $more;
    def cur: {runner_version: "2.340.0", version_status: "ok"};
    def here($n; $ago): {local: true, install_dir: "/opt/runners/\($n)",
      runner_version: "2.340.0", version_status: "ok", last_used: ($now - $ago)};
    r("api"; "studio-1"; "studio"; "online"; ["macOS","ARM64","heavy"]; here(1; 0)),
    r("api"; "studio-2"; "studio"; "online"; ["macOS","ARM64","heavy"]; here(2; 0)),
    r("web"; "studio-3"; "studio"; "online"; ["macOS","ARM64"]; here(3; 840)
      + {runner_version: "2.338.0", version_status: "outdated"}),
    r("web"; "build-linux-1"; "rack-01"; "online"; ["Linux","X64","docker"];
      cur + {busy: true, job: "integration (postgres)", job_seconds: 412}),
    r("api"; "build-linux-2"; "rack-01"; "online"; ["Linux","X64","docker"]; cur + {last_used: ($now - 11000)}),
    r("data"; "gpu-1"; "rack-02"; "online"; ["Linux","X64","gpu"]; cur + {last_used: ($now - 95000)}),
    r("data"; "old-mini"; "mini"; "offline"; ["macOS","ARM64"]; {last_used: ($now - 1900000), runner_version: "2.335.1", version_status: "outdated"})'
}

DEMO_TICK=0
_live_snapshot() {
  DEMO_TICK=$((DEMO_TICK + 1))
  local wave=(38 96 142 187 231 204 156 178 243 212 120 88)
  local cpu=${wave[$((DEMO_TICK % 12))]}
  LIVE_TSV="/opt/runners/1"$'\t'"05-02:11:00"$'\t'"$cpu.4"$'\t'"$((1900000 + cpu * 3000))"$'\t'"23"$'\t'"$((742 + DEMO_TICK))"$'\t'"e2e (chromium)"$'\n'
  LIVE_TSV+="/opt/runners/2"$'\t'"05-02:11:00"$'\t'"$((cpu / 3)).1"$'\t'"880000"$'\t'"9"$'\t'"$((51 + DEMO_TICK))"$'\t'"lint-and-typecheck"$'\n'
  LIVE_TSV+="/opt/runners/3"$'\t'"02:47:00"$'\t'"0.0"$'\t'"98000"$'\t'"3"$'\t'$'\t'$'\n'
}

_theme_init
dashboard_loop 30
