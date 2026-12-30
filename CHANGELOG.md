# Changelog

All notable changes to `gh-runner-status` are recorded here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

<!--
This file is maintained by release-please. Do NOT edit the version
sections below by hand — instead, write Conventional Commit messages
(feat:, fix:, etc.) and the next merge to master will update this
file automatically. The "Unreleased" section is what release-please
will roll into the next tagged release.
-->

## [0.3.13](https://github.com/crgeee/gh-runner-status/compare/v0.3.12...v0.3.13) (2026-12-30)


### Features

* flag out-of-date runners everywhere and update them from the dashboard ([#39](https://github.com/crgeee/gh-runner-status/issues/39)) ([e2713de](https://github.com/crgeee/gh-runner-status/commit/e2713de1da66cbd5b98a43dd1feb5361d35eff6a))


### Bug Fixes

* print valid JSON from local --json when a runner is stopped ([7e26d28](https://github.com/crgeee/gh-runner-status/commit/7e26d28361d83844d6627f5702c89ae3450e2e29))

## [0.3.12](https://github.com/crgeee/gh-runner-status/compare/v0.3.11...v0.3.12) (2026-12-30)


### Bug Fixes

* clean control characters from runner status and os too ([881a55f](https://github.com/crgeee/gh-runner-status/commit/881a55f95c54bbe9839b610edcfc86dd730d3c6d))

## [0.3.11](https://github.com/crgeee/gh-runner-status/compare/v0.3.10...v0.3.11) (2026-12-30)


### Bug Fixes

* verify runner downloads and harden input handling ([#26](https://github.com/crgeee/gh-runner-status/issues/26)) ([c4d2d6c](https://github.com/crgeee/gh-runner-status/commit/c4d2d6c287a17deb0448fd0f177d6fa329cad238))

## [0.3.10](https://github.com/crgeee/gh-runner-status/compare/v0.3.9...v0.3.10) (2026-12-30)


### Bug Fixes

* show the version a runner is really on after an update ([#24](https://github.com/crgeee/gh-runner-status/issues/24)) ([1239ed1](https://github.com/crgeee/gh-runner-status/commit/1239ed1a33fb67ff96cb6cb6f0db704a0de81834))

## [0.3.9](https://github.com/crgeee/gh-runner-status/compare/v0.3.8...v0.3.9) (2026-12-30)


### Features

* say when a new version is out and update with one key ([#22](https://github.com/crgeee/gh-runner-status/issues/22)) ([7a2e8f5](https://github.com/crgeee/gh-runner-status/commit/7a2e8f5eeb12f0f1bcba9e85fb54fac7c75b988a))


### Bug Fixes

* leave a stopped runner stopped after updating it ([7a2e8f5](https://github.com/crgeee/gh-runner-status/commit/7a2e8f5eeb12f0f1bcba9e85fb54fac7c75b988a))
* read file times correctly on Linux ([7a2e8f5](https://github.com/crgeee/gh-runner-status/commit/7a2e8f5eeb12f0f1bcba9e85fb54fac7c75b988a))

## [0.3.8](https://github.com/crgeee/gh-runner-status/compare/v0.3.7...v0.3.8) (2026-12-29)


### Features

* live dashboard with last used, hosts, and confirmed deletes ([#19](https://github.com/crgeee/gh-runner-status/issues/19)) ([1e2d077](https://github.com/crgeee/gh-runner-status/commit/1e2d077a076829d6745a8076523dd9e1796300e4))
* select runners with arrow keys, show waiting runs and CPU trend ([#21](https://github.com/crgeee/gh-runner-status/issues/21)) ([c320df4](https://github.com/crgeee/gh-runner-status/commit/c320df489fcb47facc2797ccd73ee189fafe9b44))
* show which job each runner is executing ([#18](https://github.com/crgeee/gh-runner-status/issues/18)) ([a97a5b4](https://github.com/crgeee/gh-runner-status/commit/a97a5b4e94ef1bd3305541c7c4150e7f4a7c3e39))

## [0.3.7](https://github.com/crgeee/gh-runner-status/compare/v0.3.6...v0.3.7) (2026-04-26)


### Bug Fixes

* stop dashboard auto-exiting + theme key + debug log + settings file ([#16](https://github.com/crgeee/gh-runner-status/issues/16)) ([191bab7](https://github.com/crgeee/gh-runner-status/commit/191bab7d161dbb2cfed7cbf2963ceca24eaffc05))

## [0.3.6](https://github.com/crgeee/gh-runner-status/compare/v0.3.5...v0.3.6) (2026-04-26)


### Bug Fixes

* bash 3.2 fractional read timeouts + CI portability lint ([#14](https://github.com/crgeee/gh-runner-status/issues/14)) ([c9c8f47](https://github.com/crgeee/gh-runner-status/commit/c9c8f471b8f2416ca28cdef39ba42e13c404e817))

## [0.3.5](https://github.com/crgeee/gh-runner-status/compare/v0.3.4...v0.3.5) (2026-04-26)


### Features

* visual themes (dark/light/neon) + Esc fix for arrow keys ([#12](https://github.com/crgeee/gh-runner-status/issues/12)) ([19e2f05](https://github.com/crgeee/gh-runner-status/commit/19e2f058cbb800ca6aa6a7fdeb84ed299e8d3a83))

## [0.3.4](https://github.com/crgeee/gh-runner-status/compare/v0.3.3...v0.3.4) (2026-04-26)


### Features

* setup subcommand + reboot resilience in doctor ([#10](https://github.com/crgeee/gh-runner-status/issues/10)) ([4eb89e8](https://github.com/crgeee/gh-runner-status/commit/4eb89e85d54676b9eeb75690872e3aaf15d98d4b))

## [0.3.3](https://github.com/crgeee/gh-runner-status/compare/v0.3.2...v0.3.3) (2026-04-26)


### Features

* full runner management — version, uptime, update, doctor, info ([#8](https://github.com/crgeee/gh-runner-status/issues/8)) ([7c7790b](https://github.com/crgeee/gh-runner-status/commit/7c7790b6ecdc6340736bbb37e7cf49db9a0e7a51))

## [0.3.2](https://github.com/crgeee/gh-runner-status/compare/v0.3.1...v0.3.2) (2026-04-26)


### Bug Fixes

* dashboard caching + short runner names + shell completion ([#6](https://github.com/crgeee/gh-runner-status/issues/6)) ([8d1d289](https://github.com/crgeee/gh-runner-status/commit/8d1d289eb3505543b26aeabd9e47758936e1f1cb))

## [0.3.1](https://github.com/crgeee/gh-runner-status/compare/v0.3.0...v0.3.1) (2026-04-26)


### Features

* gh-runner-status v0.1.0 ([9f3bf6a](https://github.com/crgeee/gh-runner-status/commit/9f3bf6a54ce7421e066a6c19b33a15b559ef0448))
* live TUI + add/remove + host and runner metrics ([#3](https://github.com/crgeee/gh-runner-status/issues/3)) ([7333c14](https://github.com/crgeee/gh-runner-status/commit/7333c14aec43d38c7ddfaf18150b817c88fd8ac9))
* per-runner metrics in main list + stats subcommand + bash 3.2 CI ([#4](https://github.com/crgeee/gh-runner-status/issues/4)) ([b488d38](https://github.com/crgeee/gh-runner-status/commit/b488d38fdb7b0a55d740629ad7bcb5acbb19f7c6))
* v0.2.0 — subcommands, Telegram alerts, security, tests, CI ([#1](https://github.com/crgeee/gh-runner-status/issues/1)) ([f2935ab](https://github.com/crgeee/gh-runner-status/commit/f2935ab4b4c52ed9bdb23523e97f9e648ac9e07c))

## [Unreleased]

## [0.3.0] — 2026-04-26

### Added
- **Live auto-refreshing dashboard** with single-key controls (`r` refresh, `c` command mode, `/` slash, `a` add, `h` help, `q` quit) — bare `gh runner-status` opens it in a TTY
- **Per-runner CPU and MEM** in the main `list` table for runners installed on this machine, summed across the whole agent process tree (`runsvc.sh` + `Runner.Listener` + active workers)
- `stats` subcommand: aggregate fleet view (online/offline/busy counts, total memory, top labels, OS distribution)
- `add OWNER/REPO [NAME] [LABELS]`: mints a registration token via the GitHub API, appends to the config, prints copy-paste install commands for the target machine
- `remove OWNER/REPO NAME_OR_ID`: deregisters a runner via the API; resolves id↔name so the cleanup hint always uses a valid LaunchAgent label
- `watch [SECONDS] [REPOS...]` subcommand auto-refreshes the dashboard at a custom interval; non-TTY callers (cron, pipes) get a print-and-sleep loop
- `local` subcommand expanded with PID / UPTIME / CPU / MEM / JOBS columns
- Status icons in the table (`✓` online, `✗` offline, `⚠` error). Set `NO_ICONS=1` to disable
- 49 bats tests covering arg parsing, input validation, Telegram config safety, table rendering, and metric formatters
- CI runs the bats suite on Ubuntu + macOS, **plus a second bats run under macOS `/bin/bash` 3.2** to catch bashisms (shellcheck doesn't have version-specific lint)
- kcov coverage on Ubuntu, uploaded as a workflow artifact and to Codecov when a token is set
- Pre-commit `.githooks/pre-commit` integration; SECURITY.md, CONTRIBUTING.md

### Changed
- `gh runner-status` (no args, in a TTY) now opens the live dashboard instead of a passive prompt
- Banner stripped of host uptime/load/mem — was confusing per-runner-vs-host stats; per-runner is what matters
- `JOBS` column dropped from main `list` (the API's `BUSY` is more authoritative); kept in `local` for diagnostic detail

### Security
- Repo names regex-validated before reaching `gh api` (no `../../foo` path traversal)
- Runner names regex-validated to require `actions.runner.<owner>-<repo>.<runner>` form (no `--no-block`/`default.target` reparse); rejects segments starting with `-`
- Telegram config is **parsed**, never sourced — malicious config cannot run code
- Bot token sent via `curl --config -` (stdin), never lands in argv
- Telegram message body sent via `data-urlencode "text@<tempfile>"`, immune to content with quotes or newlines
- `notify` correctly distinguishes offline vs errored repos and always alerts on total token-expiry failures regardless of `--threshold`

### Performance
- `render_table` uses a single jq pass + awk instead of ~5 jq invocations per row (was 500+ for 100 runners). 0.04s user time for ~10 runners.

### Fixed
- `[/]` and `[a]` dashboard pre-fill keys — refactored away from bash-4-only `read -e -i` so they work on macOS default `/bin/bash` 3.2
- `Ctrl-D` now exits the dashboard cleanly (was treated as a timeout, kept refreshing)
- `local` subcommand surfaces errors from `list_local_runners` instead of conflating "OS unsupported" with "no runners installed"
- `[h]elp` added to the dashboard footer hint (was missing)

## [0.1.0] — 2026-04-26

### Added
- Initial release: list self-hosted runner status across multiple repos with `gh runner-status owner/repo[,...]`
- `--json` flag for scripting
- Config file at `$XDG_CONFIG_HOME/gh-runner-status/repos`
- Colorized status (green/red/yellow) when stdout is a TTY
- Per-repo error isolation (one bad repo doesn't crash the run)
- Parallel API fetches
