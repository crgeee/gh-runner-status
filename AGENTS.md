# For bots, agents and scripts

`gh-runner-status` lists and controls self-hosted GitHub Actions runners. It is a `gh` extension written in bash.

- Using the tool: read this page to the end.
- Changing the code: go to [Working on this repo](#working-on-this-repo).

## Rules

1. **Never run bare `gh runner-status` or `watch` in a terminal.** They open a full-screen dashboard that waits for keys. Use `gh runner-status list --json`.
2. **Pass `--json`** to `list`, `local` or `stats`. No other command supports it. Don't parse the tables.
3. **Exit code 0 doesn't mean every repo worked.** `list --json` reports a failed repo as an object with an `error` field and no `name`. Check for it.
4. **Ask the user before any command marked "Ask first".**
5. **`start`, `stop`, `restart`, `logs`, `info` and `update` only reach runners on the current machine.**

## Commands

| Command | Effect | Safe? |
|---|---|---|
| `list [OWNER/REPO...] --json` | Runners in the configured repos, or the ones given | Read-only |
| `local --json` | Runners installed on this machine | Read-only |
| `stats --json` | Totals | Read-only |
| `info NAME` | One local runner, as text | Read-only |
| `logs NAME` | Recent log lines of one local runner | Read-only |
| `doctor` | Health check, as text | Read-only |
| `update` | Lists outdated local runners | Read-only |
| `update --check NAME` | Shows the update plan | Read-only |
| `last-used [OWNER/REPO...]` | Finds when runners last ran a job. Up to about 100 API calls per repo | Read-only, slow |
| `start NAME` | Starts a runner. It takes queued jobs immediately | Ask first |
| `stop NAME`, `restart NAME` | **Cuts off a running job, without a prompt** | Ask first |
| `update NAME` | Replaces the runner's software. **Cuts off a running job, without a prompt** | Ask first |
| `remove [OWNER/REPO] NAME --yes` | Unregisters a runner. Can't be undone. Refuses if it's busy | Ask first |
| `setup OWNER/REPO --yes` | Installs and starts a runner here. **Without a terminal it doesn't prompt, even if `--yes` is missing** | Ask first |
| `add OWNER/REPO` | Edits the config and **prints a registration token**. Don't log or share the output | Ask first |
| `notify` | May send a Telegram message | Ask first |

Prefix each with `gh runner-status`.

## JSON

`list --json` returns an array:

| Field | Type | Notes |
|---|---|---|
| `repo` | string | `OWNER/REPO` |
| `error` | string | Only when the lookup failed. The fields below are then missing or null |
| `name` | string | |
| `status` | string | `online` or `offline` |
| `busy` | boolean | |
| `os` | string | |
| `labels` | string[] | |
| `host` | string or null | null when unknown |
| `last_used` | number or null | Unix seconds. null when unknown |
| `local` | boolean | Only present, as `true`, for runners on this machine |
| `job`, `job_seconds` | string, number | Current job and how long it has run. Missing or null when idle or unknown |
| `runner_version` | string or null | |
| `version_status` | string | `ok`, `outdated` or `unknown` |
| `install_dir` | string | Local runners only |
| `cpu_pct`, `rss_kb`, `etime`, `jobs_active` | number, number, string, number | Local runners only. null when stopped |

`local --json` returns an array of `name`, `pid`, `running`, `etime`, `cpu_pct`, `rss_kb`, `jobs_active`. Here `name` is the full label (`actions.runner.OWNER-REPO.NAME`), and `pid` is a string. `pid`, `etime`, `cpu_pct` and `rss_kb` are null when stopped.

`stats --json` returns one object: `total`, `online`, `offline`, `err`, `busy`, `idle`, `total_cpu`, `total_mem` (KB), `local_count`, `repos`, `oses`, `top_labels`.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | It worked. For `list --json`, still check for `error` |
| 1 | It failed, or `doctor` found a problem |
| 2 | The command was typed wrong |

Error messages go to stderr.

## Recipes

```bash
# Offline runners
gh runner-status list --json | jq -r '.[] | select(.status == "offline") | "\(.repo) \(.name)"'

# Repos that couldn't be read
gh runner-status list --json | jq -r '.[] | select(.error) | "\(.repo): \(.error)"'

# What's running now
gh runner-status list --json | jq '[.[] | select(.busy) | {repo, name, host, job, job_seconds}]'

# Is it safe to stop this runner? Prints true or false
gh runner-status list OWNER/REPO --json | jq --arg n NAME 'any(.[]; .name == $n and .busy == false)'
```

## Working on this repo

- **Start at `gh-runner-status`.** It parses arguments and loads `lib/`. Each file in `lib/` says what it holds on line 2. Subcommands are `cmd_*` functions in `lib/commands.sh`, `lib/install.sh` and `lib/doctor.sh`.
- Tests are in `tests/`, docs in `docs/`.
- **It must run on bash 3.2** (the macOS default): no `mapfile`, `${var,,}`, `declare -n`, or fractional `read -t`.
- **Before you finish**, run `bash tests/lint.sh && bats tests/`. Both must pass.
- **To test functions**, source the script with `GH_RUNNER_STATUS_NO_MAIN=1`. Restore bats' EXIT trap afterwards, as the existing tests do, or failures go unreported.
- **Never test against real runners.** Stub `gh`, `launchctl` and `systemctl`.
- **Check outside input:** `validate_repo` and `validate_runner_name` before use, and strip control characters before printing.
- **Don't edit** `VERSION`, `CHANGELOG.md` or `.release-please-manifest.json`. release-please owns them.
- **PR titles** use [Conventional Commits](https://www.conventionalcommits.org/): `feat:`, `fix:`, `docs:`.
- **Examples use made-up names** like `acme-corp/api`. No real repos, hosts or home folders.
