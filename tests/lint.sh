#!/usr/bin/env bash
# Every lint check, here and in CI:  bash tests/lint.sh
# Needs shellcheck. actionlint and zizmor (workflow checks) are skipped
# when not installed, except in CI.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
failed=0

check() {
  local name="$1"; shift
  if ! command -v "$1" >/dev/null 2>&1 && [[ -z "${CI:-}" ]]; then
    echo "- $name: skipped ($1 not installed)"
  elif "$@"; then
    echo "✓ $name"
  else
    echo "✗ $name"
    failed=1
  fi
}

# Tokens, private keys, real home folders and private addresses. Placeholder
# homes (/home/you, /Users/runner) are fine.
# shellcheck disable=SC2329 # called through check
no_leaks() {
  local hits
  hits=$(git grep -nIE \
    -e 'gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}' \
    -e '[0-9]{8,10}:[A-Za-z0-9_-]{35}|-----BEGIN [A-Z ]*PRIVATE KEY' \
    -e '/(Users|home)/[A-Za-z0-9._-]+' \
    -e '(^|[^0-9.])(192\.168|10\.[0-9]{1,3}|172\.(1[6-9]|2[0-9]|3[01]))\.[0-9]{1,3}\.?[0-9]*' \
    -- . ':!tests/lint.sh' | grep -vE '/(Users|home)/(you|runner)([^A-Za-z0-9._-]|$)')
  [[ -z "$hits" ]] || { echo "$hits"; return 1; }
}

check "shell scripts" shellcheck -x -a gh-runner-status completions/*.bash docs/*.sh tests/*.sh
# SC1090/1091: sourced path is dynamic. SC2016: literal $ in fixtures.
# SC2034/2329: variables and stubs are used by the sourced script.
check "tests" shellcheck -s bash -e SC1090,SC1091,SC2016,SC2034,SC2329 tests/*.bats
check "workflows" actionlint
check "workflow security" zizmor --no-progress --quiet .github
check "no secrets or machine-specific paths" no_leaks
exit "$failed"
