#!/usr/bin/env bats
# Live snapshot, last-used, hosts, remove, and the dashboard loop.

setup() {
  # Put bats' EXIT trap back after sourcing, or failures go unreported.
  local bats_exit_trap
  bats_exit_trap=$(trap -p EXIT)
  GH_RUNNER_STATUS_NO_MAIN=1 . "${BATS_TEST_DIRNAME}/../gh-runner-status"
  eval "$bats_exit_trap"
  export HOME="$BATS_TEST_TMPDIR/home" XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
  mkdir -p "$HOME" "$XDG_CONFIG_HOME/gh-runner-status"
  CALLS="$BATS_TEST_TMPDIR/calls"
}

@test "_summarize_ps: sums each runner's process tree separately" {
  out=$(_summarize_ps <<'PS' | sort
  1     0 10-00:00:00  0.1   100 /sbin/launchd
 10     1    02:00:00  0.0   100 /bin/bash /opt/run one/runsvc.sh
 11    10    02:00:00  1.0   200 ./externals/node20/bin/node ./bin/RunnerService.js
 12    11    01:59:59  2.0   300 /opt/run one/bin/Runner.Listener run --startuptype service
 13    12       01:05 10.0   400 /opt/run one/bin.2.3.4/Runner.Worker spawnclient 1 2
 14    13       00:05 50.5  1000 node test.js
 20     1    00:10:00  0.5    50 /bin/bash /opt/two/runsvc.sh
 30     1       00:01 99.0  9999 grep Runner.Listener
PS
)
  [ "$(sed -n 1p <<<"$out")" = $'/opt/run one\t02:00:00\t63.5\t2000\t5\t13\t65' ]
  [ "$(sed -n 2p <<<"$out")" = $'/opt/two\t00:10:00\t0.5\t50\t1\t\t' ]
  [ "$(wc -l <<<"$out")" -eq 2 ]
}

@test "apply_live: running, stopped and remote rows" {
  LIVE_TSV=$'/r1\t01:00\t12.5\t2048\t5\t65\te2e\n'
  out=$(apply_live 10 sorted <<'ROWS'
{"name":"stopped","status":"online","busy":true,"local":true,"install_dir":"/r2"}
{"name":"remote","status":"online","busy":true,"job":"x","job_seconds":5}
{"name":"r1","status":"online","busy":false,"local":true,"install_dir":"/r1"}
ROWS
)
  [ "$(jq -r 'select(.name=="r1") | [.busy,.job,.job_seconds,.cpu_pct,.jobs_active] | join(",")' <<<"$out")" = "true,e2e,65,12.5,2" ]
  [ "$(jq -r 'select(.name=="stopped") | [.busy,.status] | join(",")' <<<"$out")" = "false,offline" ]
  [ "$(jq -r 'select(.name=="remote") | .job_seconds' <<<"$out")" = "15" ]
  [ "$(tail -1 <<<"$out" | jq -r .name)" = "stopped" ]
}

@test "live snapshot: real processes and log, name read once per job" {
  [ "$(uname -s)" = "Darwin" ] || skip "LaunchAgent layout"
  d="$BATS_TEST_TMPDIR/runner"; mkdir -p "$d/_diag" "$HOME/Library/LaunchAgents"
  plist="$HOME/Library/LaunchAgents/actions.runner.a-b.r1.plist"
  plutil -create xml1 "$plist"
  plutil -insert WorkingDirectory -string "$d" "$plist"
  echo '[t] WRITE LINE: 2026-01-01 00:00:00Z: Running job: e2e (web)' >"$d/_diag/Runner_20260101-000000-utc.log"
  cat >"$d/runsvc.sh" <<SH
(exec -a "$d/bin.2.3.4/Runner.Worker spawnclient" sleep 20) &
trap "kill \$!" TERM
wait
SH
  /bin/bash "$d/runsvc.sh" 3>&- & pid=$!
  sleep 1
  rows=$(enrich_with_local_meta <<<'{"repo":"a/b","name":"r1","status":"offline","busy":false}')
  _live_snapshot
  first=$(apply_live <<<"$rows")
  rm "$d/_diag/"*.log
  _live_snapshot
  second=$(apply_live <<<"$rows")
  kill "$pid"
  [ "$(jq -r '[.busy,.job] | join(",")' <<<"$first")" = "true,e2e (web)" ]
  [ "$(jq -r .job <<<"$second")" = "e2e (web)" ]
}

@test "last used: keeps the newest time per runner" {
  printf 'a/b\tr1\t100\na/b\tr2\t50\n' | _last_used_merge
  printf 'a/b\tr1\t90\na/b\tr2\t70\n' | _last_used_merge
  out=$(enrich_with_last_used <<<'{"repo":"a/b","name":"r1"}
{"repo":"a/b","name":"r2","local":true,"last_used":80}
{"repo":"a/b","name":"r3"}')
  [ "$(jq -rs 'map(.last_used // "none") | join(",")' <<<"$out")" = "100,80,none" ]
}

@test "last used: a remote runner seen busy is remembered" {
  enrich_with_last_used <<<'{"repo":"a/b","name":"r1","busy":true}' >/dev/null
  out=$(enrich_with_last_used <<<'{"repo":"a/b","name":"r1","busy":false}')
  [ "$(jq '.last_used > 1700000000' <<<"$out")" = "true" ]
}

@test "last-used scan: records registered runners only" {
  gh() {
    case "$2" in
      */actions/runners) echo '{"runners":[{"name":"r1"},{"name":"r2"}]}' ;;
      */runs\?*) echo '{"workflow_runs":[{"id":1}]}' ;;
      */runs/1/*) echo '{"jobs":[{"runner_name":"r1","completed_at":"2026-01-01T00:00:00Z"},{"runner_name":"GitHub Actions 3","completed_at":"2026-01-01T00:00:00Z"}]}' ;;
    esac
  }
  scan_last_used a/b 2>/dev/null
  [ "$(cat "$(_last_used_path)")" = $'a/b\tr1\t1767225600' ]
}

@test "hosts: first matching pattern wins, local falls back to this machine" {
  printf '# c\nmac-1 special\nmac-* mini pc\n' >"$XDG_CONFIG_HOME/gh-runner-status/hosts"
  HOSTNAME=here.local
  out=$(enrich_with_hosts <<<'{"name":"mac-1"}
{"name":"mac-2"}
{"name":"x","local":true}
{"name":"y"}')
  [ "$(jq -rs 'map(.host // "-") | join(",")' <<<"$out")" = "special,mini pc,here,-" ]
}

fake_gh() {
  gh() {
    if [[ "$*" == *DELETE* ]]; then echo "$2" >>"$CALLS"
    else echo '{"runners":[{"id":5,"name":"r1","busy":false,"status":"offline"},{"id":6,"name":"busy1","busy":true,"status":"online"}]}'; fi
  }
}

@test "remove: refuses without a terminal or --yes" {
  fake_gh; list_local_runners() { :; }
  run remove_runner a/b r1 </dev/null
  [ "$status" -eq 2 ]
  [ ! -e "$CALLS" ]
}

@test "remove: refuses a busy runner even with --yes" {
  fake_gh; list_local_runners() { :; }
  run remove_runner a/b busy1 --yes
  [ "$status" -eq 1 ]
  [ ! -e "$CALLS" ]
}

@test "remove: name alone is looked up in the configured repos" {
  fake_gh; list_local_runners() { :; }
  echo a/b >"$XDG_CONFIG_HOME/gh-runner-status/repos"
  run remove_runner r1 --yes
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "repos/a/b/actions/runners/5" ]
}

@test "remove: ambiguous name is refused" {
  fake_gh; list_local_runners() { :; }
  printf 'a/b\na/c\n' >"$XDG_CONFIG_HOME/gh-runner-status/repos"
  run remove_runner r1 --yes
  [ "$status" -eq 1 ]
  [ ! -e "$CALLS" ]
}

@test "remove: local runner has its service uninstalled and folder kept" {
  [ -z "${UNDER_KCOV:-}" ] || skip "kcov intercepts child shells"
  fake_gh
  d="$BATS_TEST_TMPDIR/runner"; mkdir -p "$d"
  printf '#!/bin/sh\necho "$1" > svc-called\n' >"$d/svc.sh"; chmod +x "$d/svc.sh"
  list_local_runners() { echo actions.runner.a-b.r1; }
  local_runner_install_dir() { echo "$d"; }
  detect_os() { echo macos; }
  run remove_runner a/b r1 --yes
  [ "$status" -eq 0 ]
  [ "$(cat "$d/svc-called")" = "uninstall" ]
}

@test "dashboard: survives idle ticks under set -e, and q quits" {
  [ -z "${UNDER_KCOV:-}" ] || skip "kcov intercepts child shells"
  export GH_RUNNER_STATUS_TICK=1
  run bash -c '{ sleep 3; printf q; } | GH_RUNNER_STATUS_NO_MAIN=1 bash -c "
    . \"$1\"; collect_base_rows() { echo \"{\\\"name\\\":\\\"r1\\\",\\\"status\\\":\\\"online\\\"}\"; }
    CONFIG_FILE=\"$2\"; dashboard_loop 30"' _ "${BATS_TEST_DIRNAME}/../gh-runner-status" <(echo) 
  [ "$status" -eq 0 ]
  [[ "$output" == *"bye!"* ]]
}

# Three rows as _dashboard_digest emits them.
fake_fleet() {
  DASHBOARD_CACHE_STATUS=ok
  DASHBOARD_KEYS=$'a/b\tr1\t1\t1\there\toutdated\t1.0.0\na/b\tr2\t1\t0\there\tok\t2.0.0\na/b\tr3\t0\t0\track\toutdated\t1.0.0'
  SEL_KEY=""; SEL_INDEX=0
  _dashboard_select 0
}

@test "select: moves, and stops at both ends" {
  fake_fleet
  [ "$SEL_NAME" = "r1" ]
  _dashboard_select -1; [ "$SEL_NAME" = "r1" ]
  _dashboard_select 1;  [ "$SEL_NAME" = "r2" ]
  _dashboard_select 9;  [ "$SEL_NAME" = "r3" ]
}

@test "select: follows the runner when rows re-sort, stays near if it vanishes" {
  fake_fleet
  _dashboard_select 1
  DASHBOARD_KEYS=$'a/b\tr2\t1\t1\there\na/b\tr1\t1\t0\there\na/b\tr3\t0\t0\track'
  _dashboard_select 0
  [ "$SEL_NAME" = "r2" ]; [ "$SEL_INDEX" -eq 0 ]
  _dashboard_select 2
  DASHBOARD_KEYS=$'a/b\tr2\t1\t1\there\na/b\tr1\t1\t0\there'
  _dashboard_select 0
  [ "$SEL_NAME" = "r1" ]
}

@test "act: remote runner names its host instead of acting" {
  fake_fleet; _dashboard_select 2
  local_runner_action() { echo "$*" >>"$CALLS"; }
  _dashboard_act stop 0
  [[ "$DASHBOARD_NOTICE" == *"rack"* ]]
  [ ! -e "$CALLS" ]
}

@test "act: stopping a busy runner needs y" {
  fake_fleet
  local_runner_action() { echo "$*" >>"$CALLS"; }
  local_runner_pid() { :; }
  _dashboard_fetch_start() { :; }
  _dashboard_act stop 0 <<<"n" >/dev/null
  [ ! -e "$CALLS" ]
  _dashboard_act stop 0 <<<"y" >/dev/null
  [ "$(cat "$CALLS")" = "stop actions.runner.a-b.r1" ]
  [ "$DASHBOARD_NOTICE" = "stopped r1" ]
}

@test "act: a failed start is reported as a failure" {
  fake_fleet; _dashboard_select 1
  local_runner_action() { echo "started"; }
  local_runner_pid() { :; }
  sleep() { :; }
  _dashboard_fetch_start() { :; }
  _dashboard_act start 0
  [[ "$DASHBOARD_NOTICE" == "could not start r2"* ]]
}

@test "digest: counts, waiting runs and trend" {
  host_load_avg() { echo "1.5 1 1"; }
  out=$(_dashboard_digest 3 "0 50" 6 0 <<<'{"repo":"a/b","name":"r1","status":"offline","cpu_pct":100,"version_status":"outdated","runner_version":"1.0.0"}')
  [ "$(sed -n 1p <<<"$out")" = "100" ]
  [[ "$(sed -n 2p <<<"$out")" == *"0 busy • 0 idle • 1 offline • 6 runs waiting, no runners online • 1 out of date"*"▁▄█"* ]]
  [ "$(sed -n 3p <<<"$out")" = $'a/b\tr1\t0\t0\t-\toutdated\t1.0.0' ]
}

@test "fetch: GitHub being unreachable keeps the last good rows" {
  DASHBOARD_CACHE_STATUS=ok
  DASHBOARD_ROWS_CACHE='{"name":"r1"}'
  DASHBOARD_CACHE_AT=0
  _dashboard_refresh_cache() { DASHBOARD_CACHE_STATUS=ok; DASHBOARD_ROWS_CACHE='{"repo":"a/b","error":"offline"}'; }
  _dashboard_fetch_start
  wait "$DASHBOARD_FETCH_PID"
  _dashboard_fetch_poll
  [ "$DASHBOARD_STALE" -eq 1 ]
  [ "$DASHBOARD_ROWS_CACHE" = '{"name":"r1"}' ]
  rm -rf "$DASHBOARD_DIR"
}

@test "arrow keys: both follow-up bytes are consumed" {
  { _read_short_peek rest; IFS= read -r after; } < <(printf '[Bq\n')
  [ "$rest" = "[B" ]
  [ "$after" = "q" ]
}

@test "setup: documented flags reach the subcommand" {
  run "${BATS_TEST_DIRNAME}/../gh-runner-status" setup not-a-repo --name x --labels y --dir /tmp/z --yes
  [[ "$output" != *"unknown option"* ]]
  [ "$status" -ne 0 ]
}

@test "newer_tool_version: only a higher, well-formed version counts" {
  VERSION=0.3.9
  gh() { rm -f "$XDG_CACHE_HOME/gh-runner-status/latest_tool_version"; echo "$TAG"; }
  _mtime() { echo 0; }  # always out of date
  TAG=v0.3.10; [ "$(newer_tool_version)" = "0.3.10" ]
  TAG=v0.3.9;  [ -z "$(newer_tool_version)" ]
  TAG=v0.2.99; [ -z "$(newer_tool_version)" ]
  TAG=$'v9.9.9\033[2J'; run newer_tool_version; [ "$status" -ne 0 ]; [ -z "$output" ]
  gh() { return 1; }; run newer_tool_version; [ "$status" -ne 0 ]
}

@test "newer_tool_version: asks GitHub once a day, even across launches" {
  VERSION=0.3.9
  gh() { echo x >>"$CALLS"; echo v0.4.0; }
  [ "$(newer_tool_version)" = "0.4.0" ]
  [ "$(newer_tool_version)" = "0.4.0" ]
  [ "$(wc -l <"$CALLS")" -eq 1 ]
  VERSION=0.4.0; [ -z "$(newer_tool_version)" ]  # after updating
  touch -t 202001010000 "$XDG_CACHE_HOME/gh-runner-status/latest_tool_version"
  newer_tool_version
  [ "$(wc -l <"$CALLS")" -eq 2 ]
}

@test "tool update: looked up on opening, then not until a day passes" {
  DASHBOARD_CACHE_STATUS=loading DASHBOARD_ROWS_CACHE=""
  _dashboard_refresh_cache() { DASHBOARD_CACHE_STATUS=ok; }
  newer_tool_version() { echo x >>"$CALLS"; echo 9.9.9; }
  unset GH_NO_EXTENSION_UPDATE_NOTIFIER
  cycle() { _dashboard_fetch_start; wait "$DASHBOARD_FETCH_PID"; _dashboard_fetch_poll; }
  cycle; cycle
  [ "$(wc -l <"$CALLS")" -eq 1 ]
  [ "$DASHBOARD_NEW_VERSION" = "9.9.9" ]
  [[ "$(render_repl_banner 0)" == *"v9.9.9 is out: press v to update"* ]]
  DASHBOARD_TOOL_CHECK_AT=$(( SECONDS - 86400 )); cycle
  [ "$(wc -l <"$CALLS")" -eq 2 ]
  # A failed check keeps what we already know; the opt-out skips it.
  newer_tool_version() { return 1; }
  DASHBOARD_TOOL_CHECK_AT=""; cycle
  [ "$DASHBOARD_NEW_VERSION" = "9.9.9" ]
  newer_tool_version() { echo x >>"$CALLS"; }
  DASHBOARD_TOOL_CHECK_AT=""; GH_NO_EXTENSION_UPDATE_NOTIFIER=1 cycle
  [ "$(wc -l <"$CALLS")" -eq 2 ]
  rm -rf "$DASHBOARD_DIR"
}

@test "tool update: a copy not installed by gh is left alone" {
  gh() { echo "$*" >>"$CALLS"; }
  _pause_for_keypress() { :; }
  DASHBOARD_NEW_VERSION=9.9.9
  run _dashboard_self_update 0 30
  [ "$status" -eq 0 ]
  [[ "$output" == *"wasn't installed with gh"* ]]
  [ ! -e "$CALLS" ]
}

@test "act: update asks first, and only for an out-of-date local runner" {
  fake_fleet
  dispatch_subcommand() { echo "$*" >>"$CALLS"; }
  _pause_for_keypress() { :; }
  _dashboard_fetch_start() { :; }
  out=$(_dashboard_act update 0 <<<"n"); [[ "$out" == *"r1 from 1.0.0? It is running a job"* ]]
  [ ! -e "$CALLS" ]
  _dashboard_act update 0 <<<"y" >/dev/null
  [ "$(cat "$CALLS")" = "update actions.runner.a-b.r1" ]
  _dashboard_select 1; _dashboard_act update 0
  [[ "$DASHBOARD_NOTICE" == "r2 has no newer version"* ]]
  _dashboard_select 1; _dashboard_act update 0
  [ "$DASHBOARD_NOTICE" = "r3 is on rack; update it from there" ]
  [ "$(wc -l <"$CALLS")" -eq 1 ]
}

@test "versions: other machines come from GitHub, this one from disk" {
  latest_runner_version() { echo 2.10.0; }
  list_local_runners() { echo actions.runner.a-b.here; }
  local_runner_install_dir() { :; }
  local_runner_version() { echo 2.10.0; }
  out=$(enrich_with_local_meta <<'ROWS' | jq -r '"\(.name) \(.runner_version) \(.version_status)"'
{"repo":"a/b","name":"here","runner_version":"2.9.0"}
{"repo":"a/b","name":"old","runner_version":"2.9.0"}
{"repo":"a/b","name":"newer","runner_version":"2.11.0"}
{"repo":"a/b","name":"none","runner_version":null}
ROWS
)
  [ "$out" = $'here 2.10.0 ok\nold 2.9.0 outdated\nnewer 2.11.0 ok\nnone null unknown' ]
}
