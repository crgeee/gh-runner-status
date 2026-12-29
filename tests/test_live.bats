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
  export GH_RUNNER_STATUS_TICK=1
  run bash -c '{ sleep 3; printf q; } | GH_RUNNER_STATUS_NO_MAIN=1 bash -c "
    . \"$1\"; collect_base_rows() { echo \"{\\\"name\\\":\\\"r1\\\",\\\"status\\\":\\\"online\\\"}\"; }
    CONFIG_FILE=\"$2\"; dashboard_loop 30"' _ "${BATS_TEST_DIRNAME}/../gh-runner-status" <(echo) 
  [ "$status" -eq 0 ]
  [[ "$output" == *"bye!"* ]]
}
