# gh-runner-status

[![CI](https://github.com/crgeee/gh-runner-status/actions/workflows/ci.yml/badge.svg)](https://github.com/crgeee/gh-runner-status/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

**See what your self-hosted GitHub Actions runners are doing, live, across every repo and machine.** A `gh` CLI extension in plain bash.

<p align="center">
  <img src="docs/images/dashboard.svg" alt="Live dashboard showing seven runners, the jobs three of them are running, a CPU trend, and one runner selected" width="100%" />
</p>

- **What's running where.** Job name and duration for every busy runner, plus the machine it lives on.
- **What it costs.** CPU and memory per runner on this machine, refreshed every 2 seconds.
- **What's stuck.** A count of workflow runs waiting for a runner, and which runners are offline.
- **What's unused.** When each runner last ran a job, so you know which to retire.
- **Do something about it.** Pick a runner with the arrow keys, then start, stop, inspect or delete it.

## Install

You need [`gh`](https://cli.github.com) (signed in) and [`jq`](https://jqlang.github.io/jq/).

```bash
brew install gh jq        # or: apt-get install -y gh jq
gh auth login
gh extension install crgeee/gh-runner-status
```

List your repos, one per line, then open the dashboard:

```bash
mkdir -p ~/.config/gh-runner-status
echo "acme-corp/api" >> ~/.config/gh-runner-status/repos
gh runner-status
```

Your `gh` account needs admin access to a repo to see its runners. macOS and Linux are supported.

**Just looking?** Try the dashboard on made-up runners, with no GitHub access needed:

```bash
git clone https://github.com/crgeee/gh-runner-status && bash gh-runner-status/docs/demo.sh
```

## Commands

| Command | What it does |
|---|---|
| `gh runner-status` | Live dashboard |
| `gh runner-status list [OWNER/REPO]` | Print the table once |
| `gh runner-status last-used` | Look up when each runner last ran a job |
| `gh runner-status start\|stop\|restart NAME` | Control a runner on this machine |
| `gh runner-status info\|logs NAME` | Inspect a runner on this machine |
| `gh runner-status setup OWNER/REPO` | Install a new runner here, start to finish |
| `gh runner-status add OWNER/REPO` | Add a repo and print manual setup steps |
| `gh runner-status remove NAME` | Unregister a runner, after confirmation |
| `gh runner-status update [NAME]` | Report outdated runners, or upgrade one |
| `gh runner-status doctor` | Health check, including reboot survival |
| `gh runner-status stats` | Fleet totals |
| `gh runner-status notify` | Telegram alert if anything is offline |

## Your first runner (zero to running in one command)

Already have `gh-runner-status` installed? Setting up a fresh self-hosted runner is one command:

```bash
gh runner-status setup acme-corp/api
```

That single command:
1. Mints a registration token via the GitHub API
2. Downloads the latest [actions/runner](https://github.com/actions/runner) tarball for your platform
3. Extracts to `~/.gh-runners/acme-corp-api-<hostname>/`
4. Runs `config.sh` non-interactively
5. Installs as a service (LaunchAgent on macOS, systemd on Linux)
6. **Patches `KeepAlive` into the LaunchAgent** so a crashed runner auto-recovers
7. Starts it
8. Polls the GitHub API until the runner reports `online` (up to 30s)
9. Adds the repo to your gh-runner-status config

Customize:

```bash
gh runner-status setup acme-corp/api \
    --name my-runner \
    --labels gpu,linux,x64 \
    --dir /opt/runners/acme-api \
    --yes              # skip the confirmation prompt
```

After it lands, run `gh runner-status doctor` to verify the host is configured for reboot resilience (auto-login, sleep settings, etc.).

## Configure your fleet manually

If you'd rather edit by hand, drop one repo per line in `~/.config/gh-runner-status/repos`:

```
acme-corp/api
acme-corp/web
acme-corp/data
```

Or use `gh runner-status add OWNER/REPO` — it appends the repo to the config and prints the registration steps without auto-installing.

## Dashboard

| Key | What it does |
|---|---|
| `↑` `↓` or `k` `j` | Select a runner |
| `i` or `Enter` | Details for the selected runner |
| `s` / `x` | Start / stop it. Stopping asks first if it's running a job |
| `l` | Its recent logs |
| `d` | Delete it from GitHub. You type its name to confirm |
| `u` | Look up when each runner was last used |
| `r` | Refresh from GitHub now |
| `c` | Type any command |
| `a` | Add a repo |
| `t` | Switch theme |
| `v` | Update this tool, when a new version is out |
| `h` | Help |
| `q` | Quit |

Start, stop and logs work for runners on the machine you're using. For the rest, the dashboard tells you which host to go to.

<p align="center">
  <img src="docs/images/details.svg" alt="Details for one runner: host, status, current job, CPU, memory, version, folder and labels" width="620" />
</p>

### How it stays light

Everything about local runners comes from a single `ps` snapshot every 2 seconds, not a process per runner. On an M1 Max with 19 runners listed and none running, the dashboard used about 7% of one core. GitHub is polled in the background every 30 seconds, so the screen never waits on the network. If GitHub can't be reached, the last good data stays up and is marked as such.

To make it lighter still:

```bash
GH_RUNNER_STATUS_TICK=5 gh runner-status watch 60   # redraw every 5s, poll GitHub every 60s
```

## What the columns mean

The table includes **CPU, MEM, UPTIME, and VERSION** automatically for runners installed on this machine. Process metrics are summed across the agent tree (`runsvc.sh` + `Runner.Listener` + active workers), so numbers reflect real usage when a job is running. Outdated versions are marked with a trailing `*`.

The **JOB** column shows what each busy runner is executing and for how long, e.g. `coverage (api) 12m`. Runners on this machine are read from their own process and log; runners elsewhere are looked up through the GitHub API, and only when one is busy.

**LAST USED** comes from local job logs for runners on this machine. GitHub doesn't report it, so for other machines the tool remembers each time it sees a runner busy, and `gh runner-status last-used` backfills from the last 100 workflow runs per repo (up to about 100 API calls each). `-` means unknown.

**HOST** is this machine's name for runners installed here. GitHub doesn't report it for the others; name them in `~/.config/gh-runner-status/hosts`, one `PATTERN HOST` per line:

```
build-mac-*  mac-mini
```

## Removing a runner

`gh runner-status remove NAME`, or `d` in the dashboard, unregisters a runner after you confirm. It refuses while the runner is busy. If the runner is installed on this machine its service is uninstalled too; its folder is kept. Scripts must pass `--yes`.

## Reboot resilience

`doctor` doesn't just check that runners are online — it checks the host is configured to *stay* online after a reboot:

- **macOS auto-login** — LaunchAgents only fire on user login. Without auto-login, a headless reboot leaves all runners offline until someone physically signs in. `doctor` flags this with the exact System Settings path to fix it.
- **`pmset` sleep** — if the mac sleeps, runners stop responding. `doctor` checks `sleep=0` and shows the `pmset` command to set it.
- **LaunchAgent `KeepAlive`** — without it, a single Runner.Listener crash leaves you offline. `setup` adds this automatically; `doctor` flags any runner missing it.
- **Linux systemd `Restart=`** — flags runners with `Restart=no` (won't recover from crashes).

```
$ gh runner-status doctor
Health check (latest runner version: 2.334.0)

  ✗ actions.runner.acme-api.runner-1
      - LaunchAgent missing KeepAlive — runner won't auto-restart on crash

Host resilience:
  ✗ auto-login not enabled — runners will NOT auto-start after reboot
      fix: System Settings → Users & Groups → Login Options → Automatic login
  ✓ system sleep disabled (sleep=0)
```

## Update + doctor

```bash
$ gh runner-status update
Checking latest=2.334.0, installed runners:

  actions.runner.acme-corp-api.runner-1   2.334.0  ✓ up-to-date
  actions.runner.acme-corp-api.runner-2   2.334.0  ✓ up-to-date
  actions.runner.acme-corp-web.runner-1   2.333.1  ⚠ outdated

To upgrade an outdated runner: gh runner-status update <name>
```

```bash
$ gh runner-status update runner-1     # actually does it
Upgrade plan for actions.runner.acme-corp-web.runner-1:
  Install dir:  /opt/actions-runner
  Current:      2.333.1
  Latest:       2.334.0

Stopping ...
Downloading actions-runner-linux-x64-2.334.0.tar.gz ...
Extracting into /opt/actions-runner ...
Starting ...
Updated to 2.334.0.
```

A runner that was stopped stays stopped after an update.

`doctor` runs a full health check across the fleet — flags stopped runners, missing install dirs, outdated versions:

```bash
$ gh runner-status doctor
Health check (latest runner version: 2.334.0)

  ✓ actions.runner.acme-corp-api.runner-1
  ✓ actions.runner.acme-corp-api.runner-2
  ✗ actions.runner.acme-corp-web.runner-1
      - not running
      - outdated (2.333.1, latest 2.334.0)

1 issue(s) found across the fleet.
```

## Telegram alerts

Set up the bot once:

```bash
mkdir -p ~/.config/gh-runner-status
cat > ~/.config/gh-runner-status/telegram <<'EOF'
TELEGRAM_BOT_TOKEN=123456:ABC...           # from @BotFather
TELEGRAM_CHAT_ID=-1001234567890            # from @userinfobot
EOF
chmod 600 ~/.config/gh-runner-status/telegram
```

Drop into cron:

```cron
*/15 * * * * you gh runner-status notify >/dev/null 2>&1
```

`--threshold N` only alerts when ≥N runners are offline. Errored repo lookups (e.g. expired token) always alert regardless of threshold — silent failure is the worst outcome.

## Themes

Three themes for the dashboard, table, and prompts:

| Theme | When to use |
|---|---|
| `dark` (default) | Dark-background terminals — bright cyan banner, vivid green/red/yellow status |
| `light` | Light-background terminals — bold blue banner, less dim grey |
| `neon` | Maximum pop — hot pink banner, bright cyan prompts, vivid greens/reds/oranges |

<p align="center">
  <img src="docs/images/theme-light.svg" alt="Dashboard in the light theme" width="49%" />
  <img src="docs/images/theme-neon.svg" alt="Dashboard in the neon theme" width="49%" />
</p>

Three ways to set it, in priority order:

```bash
# 1. In the dashboard, press [t] to cycle dark → neon → light → dark
#    (persists automatically)

# 2. CLI subcommand — persists to settings file
gh runner-status theme neon
gh runner-status theme next     # cycle

# 3. Inline env var — wins over the settings file
GH_RUNNER_STATUS_THEME=neon gh runner-status
```

Settings file is `~/.config/gh-runner-status/settings` (key=value format).

Status icons (`✓`/`✗`/`⚠`) prefix each row by default. Set `NO_ICONS=1` to disable for ASCII-only environments or log viewers that don't render unicode.

## Debug logging

If the dashboard misbehaves (unexpected exit, refresh stalls, key presses ignored), enable the debug log to capture events:

```bash
GH_RUNNER_STATUS_DEBUG=1 gh runner-status
# events go to ~/.local/state/gh-runner-status/debug.log
```

Logs key presses, EOF events, refresh cycles, theme cycles, and quit transitions. Strip the env var to disable.

## Shell autocomplete

```bash
echo 'source ~/.local/share/gh/extensions/gh-runner-status/completions/gh-runner-status.bash' >> ~/.bashrc
```

Tab-completes subcommands, runner short names (for `start/stop/restart/logs/info/update`), and configured repos. Works for both `gh runner-status <TAB>` and `gh-runner-status <TAB>`.

## Install + upgrade + uninstall

```bash
gh extension install crgeee/gh-runner-status     # install
gh extension upgrade gh-runner-status            # upgrade
gh extension remove  gh-runner-status            # uninstall
```

The dashboard looks for a new release at most once a day, in the background. When there is one, it says so at the top; press `v` to update and carry on in the new version. Set `GH_NO_EXTENSION_UPDATE_NOTIFIER=1` to turn the check off.

The `~/.config/gh-runner-status/` directory survives uninstall so a re-install picks up your fleet.

## Security model

See [SECURITY.md](SECURITY.md). Highlights:

- Repo + runner names regex-validated before reaching `gh api` / `launchctl` / `systemctl` / `tail` (no `../../foo` path traversal, no `--no-block` reparse)
- Telegram config is **parsed** with a key allowlist, never sourced — malicious config can't run code
- Bot token sent via `curl --config -` (stdin), never lands in argv
- `set -euo pipefail` throughout; `EXIT` trap cleans up temp files

Found a security issue? Please don't open a public issue — see [SECURITY.md](SECURITY.md).

## Local control targets

`start`/`stop`/`restart`/`logs`/`update`:
- **macOS** — LaunchAgents at `~/Library/LaunchAgents/actions.runner.*.plist` (the path GitHub's installer uses)
- **Linux** — `systemd` user services or system services named `actions.runner.*.service`

## JSON output

`--json` works on `list`, `local`, `stats`, and `notify` for piping into `jq` or other automation:

```bash
gh runner-status --json | jq '.[] | select(.status == "offline")'
```

## Contributing

PRs welcome — see [CONTRIBUTING.md](CONTRIBUTING.md). The project is intentionally tiny: pure bash, no build step, dev-only deps are `bats-core` + `shellcheck` (CI installs them automatically).

```bash
git clone https://github.com/crgeee/gh-runner-status
cd gh-runner-status
shellcheck gh-runner-status     # lint
bats tests/                     # hermetic tests, no network
bash docs/demo.sh               # dashboard on made-up runners
python3 docs/make-images.py     # regenerate the README images
./gh-runner-status owner/repo   # smoke test
```

CI matrix: shellcheck + bats on Ubuntu + macOS bash 5 + macOS bash 3.2 (the system default — Apple froze it at GPLv2). Conventional Commits drive automated releases via release-please.

## License

MIT. See [LICENSE](LICENSE).
