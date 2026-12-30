#!/usr/bin/env bats
# Input validation: regex guards on repo names and runner names.
# Source-loaded so we can call validate_* directly without hitting `gh`.

setup() {
  # Put bats' EXIT trap back after sourcing, or failures go unreported.
  local bats_exit_trap; bats_exit_trap=$(trap -p EXIT)
  GH_RUNNER_STATUS_NO_MAIN=1 . "${BATS_TEST_DIRNAME}/../gh-runner-status"
  eval "$bats_exit_trap"
  SCRIPT="${BATS_TEST_DIRNAME}/../gh-runner-status"
}

@test "validate_repo rejects path traversal" {
  run validate_repo "owner/../../etc/passwd"
  [ "$status" -eq 1 ]
  [[ "$output" == *"invalid repo"* ]]
}

@test "validate_repo rejects query string" {
  run validate_repo 'owner/repo?leak=1'
  [ "$status" -eq 1 ]
}

@test "validate_repo rejects fragment" {
  run validate_repo 'owner/repo#frag'
  [ "$status" -eq 1 ]
}

@test "validate_repo rejects empty repo segments" {
  run validate_repo "owner/"
  [ "$status" -eq 1 ]
}

@test "validate_repo rejects single-segment repo" {
  run validate_repo "owner"
  [ "$status" -eq 1 ]
}

@test "validate_repo accepts canonical owner/repo" {
  run validate_repo "valid-owner/valid-repo"
  [ "$status" -eq 0 ]
}

@test "validate_repo accepts dots and underscores" {
  run validate_repo "my.org/my_repo.name-1"
  [ "$status" -eq 0 ]
}

@test "validate_runner_name rejects shell-flag prefix" {
  run validate_runner_name "actions.runner.--no-block"
  [ "$status" -eq 1 ]
}

@test "validate_runner_name rejects systemd target" {
  run validate_runner_name "default.target"
  [ "$status" -eq 1 ]
}

@test "validate_runner_name rejects single-segment after prefix" {
  run validate_runner_name "actions.runner.foo"
  [ "$status" -eq 1 ]
}

@test "validate_runner_name rejects without actions.runner. prefix" {
  run validate_runner_name "evil-name"
  [ "$status" -eq 1 ]
}

@test "validate_runner_name accepts canonical shape" {
  run validate_runner_name "actions.runner.fake-org.runner-1"
  [ "$status" -eq 0 ]
}

@test "validate_runner_name accepts owner-with-dots" {
  run validate_runner_name "actions.runner.my.org-my-repo.runner-1"
  [ "$status" -eq 0 ]
}

@test "CLI: --threshold rejects non-numeric" {
  run "$SCRIPT" notify --threshold abc
  [ "$status" -eq 2 ]
  [[ "$output" == *"non-negative integer"* ]]
}

@test "CLI: --threshold without value gives clear error" {
  run "$SCRIPT" notify --threshold
  [ "$status" -eq 2 ]
  [[ "$output" == *"non-negative integer"* ]]
}

@test "CLI: --config without value gives clear error" {
  run "$SCRIPT" --config
  [ "$status" -eq 2 ]
  [[ "$output" == *"requires a value"* ]]
}

@test "validate_repo rejects dot segments" {
  for r in ../.. ./x x/.. ../x x/.; do
    run validate_repo "$r"
    [ "$status" -eq 1 ]
  done
  run validate_repo "my.org/.github"
  [ "$status" -eq 0 ]
}

@test "runner names, labels and errors cannot carry terminal escapes" {
  gh() { printf '%s' '{"runners":[{"name":"a\u001b[2Jb","status":"online","busy":false,"os":"x\u001b","labels":[{"name":"l\u0007"}]}]}'; }
  [ "$(fetch_runners a/b | jq -r '.name + " " + .labels[0] + " " + .os')" = "a[2Jb l x" ]
  gh() { printf 'bad\033]0;x\007'; return 1; }
  [ "$(fetch_runners a/b | jq -r .error)" = "bad ]0;x " ]
}

@test "telegram_send rejects values that could alter the curl config" {
  curl() { touch "$BATS_TEST_TMPDIR/sent"; echo 200; }
  TELEGRAM_BOT_TOKEN=$'1:a"\nurl = "http://evil' TELEGRAM_CHAT_ID=1 run telegram_send hi
  [ "$status" -eq 1 ]
  [ ! -e "$BATS_TEST_TMPDIR/sent" ]
  TELEGRAM_BOT_TOKEN=1:aB_-c TELEGRAM_CHAT_ID=-100 run telegram_send hi
  [ "$status" -eq 0 ]
}

@test "completion never runs commands found in the repos file" {
  mkdir -p "$BATS_TEST_TMPDIR/c/gh-runner-status"
  printf 'a/b\n$(touch${IFS}%s/pwned)\n' "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/c/gh-runner-status/repos"
  XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/c" run bash -c '. "$1"
    COMP_WORDS=(gh-runner-status list ""); COMP_CWORD=2
    _gh_runner_status_complete; echo "${COMPREPLY[*]}"' _ "${BATS_TEST_DIRNAME}/../completions/gh-runner-status.bash"
  [ "$output" = "a/b" ]
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
}
