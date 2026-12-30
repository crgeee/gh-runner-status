#!/usr/bin/env bats
# Coverage for runner version detection, latest-version caching, and
# update/info/doctor argument handling.

setup() {
  # Put bats' EXIT trap back after sourcing, or failures go unreported.
  local bats_exit_trap; bats_exit_trap=$(trap -p EXIT)
  GH_RUNNER_STATUS_NO_MAIN=1 . "${BATS_TEST_DIRNAME}/../gh-runner-status"
  eval "$bats_exit_trap"
  TMPDIR_TEST=$(mktemp -d)
  SCRIPT="${BATS_TEST_DIRNAME}/../gh-runner-status"
}

teardown() {
  rm -rf "$TMPDIR_TEST"
}

# ---------------------------------------------------------------------------
# local_runner_version: pick highest bin.X.Y.Z dir, ignore non-version dirs
# ---------------------------------------------------------------------------

@test "version: empty install dir returns empty" {
  local_runner_install_dir() { echo ""; }
  run local_runner_version "actions.runner.x.y"
  [ -z "$output" ]
}

@test "version: picks the highest bin.X.Y.Z directory" {
  local install
  install=$(mktemp -d)
  mkdir -p "$install/bin.2.333.1" "$install/bin.2.334.0" "$install/bin.2.335.0" "$install/bin"
  local_runner_install_dir() { echo "$install"; }
  run local_runner_version "actions.runner.x.y"
  [ "$output" = "2.335.0" ]
  rm -rf "$install"
}

@test "version: handles installs with only bin/ (no versioned dir)" {
  local install
  install=$(mktemp -d)
  mkdir -p "$install/bin"
  local_runner_install_dir() { echo "$install"; }
  run local_runner_version "actions.runner.x.y"
  [ -z "$output" ]
  rm -rf "$install"
}

@test "version: ignores non-version directories" {
  local install
  install=$(mktemp -d)
  mkdir -p "$install/bin.2.334.0" "$install/_diag" "$install/_work" "$install/bin"
  local_runner_install_dir() { echo "$install"; }
  run local_runner_version "actions.runner.x.y"
  [ "$output" = "2.334.0" ]
  rm -rf "$install"
}

@test "version: install dir with dots in path doesn't break sort" {
  # Reproduces Copilot finding: full-path sort would mis-order.
  local install
  install=$(mktemp -d)
  mv "$install" "${install}.with.dots"
  install="${install}.with.dots"
  mkdir -p "$install/bin.2.333.1" "$install/bin.2.334.0"
  local_runner_install_dir() { echo "$install"; }
  run local_runner_version "actions.runner.x.y"
  [ "$output" = "2.334.0" ]
  rm -rf "$install"
}

# ---------------------------------------------------------------------------
# runner_version_status: ok / outdated / unknown
# ---------------------------------------------------------------------------

@test "version_status: matching versions return ok" {
  latest_runner_version() { echo "2.334.0"; }
  run runner_version_status "2.334.0"
  [ "$output" = "ok" ]
}

@test "version_status: mismatched versions return outdated" {
  latest_runner_version() { echo "2.334.0"; }
  run runner_version_status "2.333.1"
  [ "$output" = "outdated" ]
}

@test "version_status: empty installed returns unknown" {
  latest_runner_version() { echo "2.334.0"; }
  run runner_version_status ""
  [ "$output" = "unknown" ]
}

@test "version_status: empty latest returns unknown" {
  latest_runner_version() { echo ""; }
  run runner_version_status "2.333.1"
  [ "$output" = "unknown" ]
}

# ---------------------------------------------------------------------------
# update arg parsing
# ---------------------------------------------------------------------------

@test "update: rejects unknown options" {
  # Script's top-level parser catches --bogus as an unknown option
  # before update's own subcommand-flag check; either way, exit 2 + a
  # message containing "unknown" is the contract.
  run "$SCRIPT" update --bogus runner-1
  [ "$status" -eq 2 ]
  [[ "$output" == *"unknown"* ]]
}

@test "update: rejects multiple runner names" {
  run "$SCRIPT" update runner-1 runner-2
  [ "$status" -eq 2 ]
  [[ "$output" == *"at most one"* ]]
}

@test "update: --check before name parses correctly" {
  # Just verify the parser doesn't reject this combination — won't
  # actually execute since the runner isn't real.
  run "$SCRIPT" update --check actions.runner.fake.runner
  [[ "$output" != *"unknown flag"* ]]
  [[ "$output" != *"at most one"* ]]
}

@test "update: a stopped runner stays stopped, a running one is restarted" {
  _resolve_runner_label() { echo actions.runner.a-b.r1; }
  local_runner_install_dir() { echo "$TMPDIR_TEST"; }
  local_runner_version() { echo 1.0.0; }
  latest_runner_version() { echo 2.0.0; }
  download_runner() { :; }; tar() { :; }
  local_runner_pid() { cat "$TMPDIR_TEST/pid" 2>/dev/null || true; }
  local_runner_action() {
    echo "$1" >>"$TMPDIR_TEST/calls"
    if [ "$1" = stop ]; then rm -f "$TMPDIR_TEST/pid"; fi
  }
  run dispatch_subcommand update r1
  [ "$status" -eq 0 ]
  [[ "$output" == *"stays stopped"* ]]
  [ ! -e "$TMPDIR_TEST/calls" ]

  download_runner() { return 1; }
  run dispatch_subcommand update r1
  [ "$status" -ne 0 ]
  [ ! -e "$TMPDIR_TEST/calls" ]

  download_runner() { :; }
  echo 42 >"$TMPDIR_TEST/pid"
  run dispatch_subcommand update r1
  [ "$status" -eq 0 ]
  [ "$(paste -sd, "$TMPDIR_TEST/calls")" = "stop,start" ]
}

@test "version: the bin folder in use wins over leftover versioned ones" {
  mkdir -p "$TMPDIR_TEST/bin" "$TMPDIR_TEST/bin.2.338.2"
  printf '{\n "targets": {\n  "Runner.Listener/2.339.1": {},\n  "Runner.Common/2.0.0": {}\n' \
    >"$TMPDIR_TEST/bin/Runner.Listener.deps.json"
  local_runner_install_dir() { echo "$TMPDIR_TEST"; }
  run local_runner_version "actions.runner.x.y"
  [ "$output" = "2.339.1" ]
}

@test "download_runner: keeps only a file matching GitHub's checksum" {
  out="$TMPDIR_TEST/r.tgz"
  # sha256 of "good"
  sum=770e607624d689265ca6c44884d0807d9b054d23c473c106c72be9de08b7376c
  gh() { echo "{\"assets\":[{\"name\":\"r.tgz\",\"digest\":$DIGEST}]}"; }
  curl() { printf '%s' "$BODY" >"$out"; }
  DIGEST="\"sha256:$sum\"" BODY=good
  run download_runner 1.2.3 r.tgz "$out"; [ "$status" -eq 0 ]; [ -f "$out" ]
  BODY=evil
  run download_runner 1.2.3 r.tgz "$out"; [ "$status" -eq 1 ]; [ ! -e "$out" ]
  [[ "$output" == *"checksum mismatch"* ]]
  DIGEST=null BODY=good
  run download_runner 1.2.3 r.tgz "$out"; [ "$status" -eq 1 ]; [ ! -e "$out" ]
}

@test "local --json: valid when some runners are stopped" {
  list_local_runners() { printf 'actions.runner.a-b.up\nactions.runner.a-b.down\n'; }
  local_runner_pid() { if [[ "$1" == *.up ]]; then echo 42; fi; }
  local_runner_metrics_for_pid() { if [ -n "$1" ]; then echo '01:00|2.5|100|1'; else echo '|||'; fi; }
  JSON_OUTPUT=1 run dispatch_subcommand local
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.[] | [.running, .pid, .cpu_pct]]' <<<"$output")" = '[[true,"42",2.5],[false,null,null]]' ]
}
