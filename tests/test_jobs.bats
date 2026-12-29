#!/usr/bin/env bats
# "What is this runner executing?" — local log/process inspection, the
# API fallback for other machines, and the JOB column.

setup() {
  # The script installs its own EXIT trap; put bats' back afterwards, or a
  # failing test vanishes from the report instead of showing "not ok".
  local bats_exit_trap
  bats_exit_trap=$(trap -p EXIT)
  GH_RUNNER_STATUS_NO_MAIN=1 . "${BATS_TEST_DIRNAME}/../gh-runner-status"
  eval "$bats_exit_trap"
  DIR="$BATS_TEST_TMPDIR/runner"
  mkdir -p "$DIR/_diag"
}

log_line() { echo "[t INFO Terminal] WRITE LINE: 2026-01-01 00:00:00Z: $1" >>"$DIR/_diag/${2:-Runner_20260101-000000-utc.log}"; }

@test "job name: the last job started and not completed" {
  log_line "Running job: old"
  log_line "Job old completed with result: Succeeded"
  log_line "Running job: coverage (api)"
  [ "$(_job_name_from_log "$DIR")" = "coverage (api)" ]
}

@test "job name: empty once the job completed" {
  log_line "Running job: old"
  log_line "Job old completed with result: Failed"
  [ -z "$(_job_name_from_log "$DIR")" ]
}

@test "job name: reads the newest log" {
  log_line "Running job: stale"
  log_line "Running job: current" Runner_20260102-000000-utc.log
  [ "$(_job_name_from_log "$DIR")" = "current" ]
}

@test "enrich_with_remote_jobs: matches a busy runner to its job" {
  gh() {
    case "$2" in
      *"/runs?"*) echo '{"workflow_runs":[{"id":7}]}' ;;
      *"/runs/7/jobs"*) echo '{"jobs":[
        {"name":"done","status":"completed","runner_name":"r1","started_at":"2026-01-01T00:00:00Z"},
        {"name":"waiting","status":"queued","runner_name":null,"started_at":"2026-01-01T00:00:00Z"},
        {"name":"e2e","status":"in_progress","runner_name":"r1","started_at":"2026-01-01T00:00:00Z"}]}' ;;
    esac
  }
  rows='{"repo":"a/b","name":"r1","busy":true}
{"repo":"a/b","name":"r2","busy":false}'
  out=$(enrich_with_remote_jobs <<<"$rows")
  [ "$(jq -rs '.[0].job' <<<"$out")" = "e2e" ]
  [ "$(jq -rs '.[0].job_seconds > 0' <<<"$out")" = "true" ]
  [ "$(jq -rs '.[1].job' <<<"$out")" = "null" ]
}

@test "enrich_with_remote_jobs: no API calls when nothing needs a lookup" {
  gh() { echo called >>"$BATS_TEST_TMPDIR/calls"; }
  rows='{"repo":"a/b","name":"r1","busy":true,"local":true}
{"repo":"a/b","name":"r2","busy":false}'
  out=$(enrich_with_remote_jobs <<<"$rows")
  [ "$out" = "$rows" ]
  [ ! -e "$BATS_TEST_TMPDIR/calls" ]
}

@test "enrich_with_remote_jobs: API failure keeps the rows" {
  gh() { return 1; }
  rows='{"repo":"a/b","name":"r1","busy":true}'
  out=$(enrich_with_remote_jobs <<<"$rows")
  [ "$out" = "$rows" ]
}

@test "render_table: JOB column shows name and elapsed time" {
  run render_table '{"repo":"a/b","name":"r1","status":"online","busy":true,"job":"e2e","job_seconds":750,"labels":["x"]}'
  [[ "$output" == *"JOB"* ]]
  [[ "$output" == *"e2e 12m"* ]]
}

@test "render_table: job names cannot inject terminal escapes" {
  run render_table '{"repo":"a/b","name":"r1","status":"online","busy":true,"job":"x\u001b[2Jy","job_seconds":5,"labels":[]}'
  [[ "$output" != *$'\e'* ]]
  [[ "$output" == *"x[2Jy 5s"* ]]
}
