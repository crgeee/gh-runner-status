# Contributing

Thanks for considering a contribution! This is a small bash project — keeping the code easy to read and the dependency surface minimal are explicit goals.

## Quick start

```bash
git clone https://github.com/crgeee/gh-runner-status
cd gh-runner-status

# Install dev tools (one-time)
brew install bats-core shellcheck actionlint zizmor    # macOS (last two optional)
# or: apt-get install bats shellcheck  # Linux

# Run the suite
bats tests/

# Lint
bash tests/lint.sh

# Smoke test against your own repo
./gh-runner-status owner/repo
```

## Style

- **Pure bash 3.2 compatible.** `mapfile`, `${!var@a}`, namerefs, etc. are off-limits because macOS ships bash 3.2.
- **`set -euo pipefail` everywhere.** New code should fail loudly, not silently.
- **Quote your variable expansions.** `"$var"`, not `$var`. shellcheck enforces this.
- **One-line comments for non-obvious whys.** Don't restate the code.
- **Lifecycle scripts of dependencies must be safe to run.** This includes anything you add to bats helper paths.

## Testing

New behavior gets a bats test. Hermetic tests preferred — source the script with `GH_RUNNER_STATUS_NO_MAIN=1` and call functions directly rather than spawning the CLI.

```bash
# Example
@test "validate_repo accepts dots" {
  GH_RUNNER_STATUS_NO_MAIN=1 . "${BATS_TEST_DIRNAME}/../gh-runner-status"
  run validate_repo "my.org/my.repo"
  [ "$status" -eq 0 ]
}
```

## Changing how the dashboard looks

`bash docs/demo.sh` runs the real dashboard on made-up runners, so you can try changes without a fleet. If the look changes, regenerate the README images with `python3 docs/make-images.py` (standard library only). Never put real repo, host or runner names in them.

## PR workflow

1. Fork + branch (`git checkout -b feat/your-thing`)
2. Make your change with tests
3. `bash tests/lint.sh && bats tests/` — both must pass
4. Open PR. CI runs lint + tests on Ubuntu + macOS automatically
5. After CI green and review, the maintainer merges

## Scope

In scope:
- Bug fixes
- New subcommands that fit the "one CLI command per fleet operation" model
- Additional alert backends (Slack, Discord, email — same API as `notify`)
- Cross-platform improvements (Linux, WSL, BSDs)

Out of scope:
- Persistent daemons / background services
- Anything that requires a runtime beyond bash + standard Unix tools
- Replacing `gh` with a direct API client

If you're not sure, open an issue first.

## Commit messages and releases

This repo uses [Conventional Commits](https://www.conventionalcommits.org/) to drive **automated versioning + GitHub releases** via [release-please](https://github.com/googleapis/release-please).

| Prefix | Version bump | Example |
|---|---|---|
| `feat:` | minor (`0.x.0` → `0.(x+1).0`) | `feat: add stats subcommand` |
| `fix:` | patch (`0.x.y` → `0.x.(y+1)`) | `fix: handle Ctrl-D in dashboard loop` |
| `feat!:` or footer `BREAKING CHANGE:` | major | `feat!: drop bash 3.2 support` |
| `docs:`, `chore:`, `test:`, `refactor:`, `review:` | none | won't trigger a release |

When PRs with `feat:` / `fix:` titles land on `master`, release-please opens (or updates) a single **"release PR"**. Merging that release PR:

1. Bumps `VERSION` in `gh-runner-status` (annotated `# x-release-please-version`)
2. Updates `CHANGELOG.md` (rolls `[Unreleased]` into a dated section)
3. Tags the merge commit `vX.Y.Z`
4. Creates a GitHub release with the changelog body

End users get the new version on their next `gh extension upgrade gh-runner-status`.

**Don't manually edit:**
- `VERSION="X.Y.Z"` in `gh-runner-status`
- The `[X.Y.Z] — DATE` sections of `CHANGELOG.md`
- `.release-please-manifest.json`

Just write good commit messages; release-please does the rest.

Imperative mood, focused on the why.

## Security issues

See [SECURITY.md](SECURITY.md). Please don't file public issues for vulnerabilities.
