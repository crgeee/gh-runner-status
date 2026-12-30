# Guide

The details. For the quick start, see the [README](../README.md).

- [What the columns mean](#what-the-columns-mean)
- [All dashboard keys](#all-dashboard-keys)
- [Setting up a runner](#setting-up-a-runner)
- [Removing a runner](#removing-a-runner)
- [Updating runners](#updating-runners)
- [Surviving a reboot](#surviving-a-reboot)
- [Telegram alerts](#telegram-alerts)
- [Themes](#themes)
- [Tab completion](#tab-completion)
- [Performance](#performance)
- [Debug log](#debug-log)
- [Uninstall](#uninstall)
- [Files and settings](#files-and-settings)

## What the columns mean

| Column | Meaning |
|---|---|
| HOST | The machine it lives on |
| STATUS | `online` or `offline`, according to GitHub |
| BUSY | Whether it's running a job |
| JOB | The job, and how long it has been running |
| LAST USED | When it last ran a job. `-` means unknown |
| UPTIME, CPU, MEM | Only for runners on this machine. Includes the job's own processes |
| VERSION | The runner software. `*` means out of date |

**Naming other machines.** GitHub doesn't say where a runner lives. Name them in `~/.config/gh-runner-status/hosts`, one `PATTERN HOST` per line:

```
build-mac-*  mac-mini
```

**Filling in LAST USED.** GitHub doesn't report this either. For other machines, run `gh runner-status last-used` (or press `u`). It searches the last 100 workflow runs per repo, using up to about 100 API calls each.

## All dashboard keys

| Key | What it does |
|---|---|
| `↑` `↓` or `k` `j` | Select a runner |
| `i` or `Enter` | Details for the selected runner |
| `s` / `x` | Start / stop it. Stopping asks first if it's running a job |
| `l` | Its recent logs |
| `d` | Delete it from GitHub. You type its name to confirm |
| `g` | Update its runner software, if out of date. Asks first |
| `u` | Look up when each runner was last used |
| `r` | Refresh from GitHub now |
| `c` | Type any command |
| `a` | Add a repo |
| `t` | Switch theme |
| `v` | Update this tool, when a new version is out |
| `h` | Help |
| `q` | Quit |

<p align="center">
  <img src="images/details.svg" alt="Details for one runner: host, status, current job, CPU, memory, version, folder and labels" width="620" />
</p>

## Setting up a runner

```bash
gh runner-status setup acme-corp/api
```

This registers, downloads, installs and starts a runner on this machine, then waits up to 30 seconds for it to come online. The download must match GitHub's published checksum. On macOS it also makes the runner restart itself after a crash.

Options:

```bash
gh runner-status setup acme-corp/api \
    --name my-runner \
    --labels gpu,linux,x64 \
    --dir /opt/runners/acme-api \
    --yes              # skip the confirmation prompt
```

**Setting up on a different machine?** `gh runner-status add OWNER/REPO` prints the commands to paste there. They contain a registration token that works for about an hour, so keep it private.

## Removing a runner

`gh runner-status remove NAME`, or `d` in the dashboard.

- You confirm by typing its name. Scripts must pass `--yes`.
- It refuses while the runner is busy.
- If the runner is on this machine, its service is uninstalled too. Its folder is kept.

## Updating runners

```bash
gh runner-status update                  # list what's outdated
gh runner-status update --check NAME     # show the plan, change nothing
gh runner-status update NAME             # do it
```

- **If the runner is busy, its job is cut off.** Check first.
- A running runner is restarted. A stopped one stays stopped.

In the dashboard, the top line counts runners that are out of date. Select one and press `g` to update it. That works on the machine it lives on.

**Usually you can leave them alone.** Runners update themselves when they're online, unless that was turned off. One that has been offline for a while will show as out of date until it reconnects.

## Surviving a reboot

`gh runner-status doctor` checks each runner, and whether this machine will bring them back by itself:

| It checks | Because |
|---|---|
| macOS automatic login | Runners only start once someone logs in |
| macOS sleep is off | Runners go offline when the Mac sleeps |
| macOS `KeepAlive` | Without it, a crashed runner stays down |
| Linux `Restart=` | Same reason |

It prints how to fix whatever it finds.

## Telegram alerts

**1.** Get a token from @BotFather and your chat ID from @userinfobot.

**2.** Save them:

```bash
cat > ~/.config/gh-runner-status/telegram <<'EOF'
TELEGRAM_BOT_TOKEN=123456:ABC...
TELEGRAM_CHAT_ID=-1001234567890
EOF
chmod 600 ~/.config/gh-runner-status/telegram
```

**3.** Check every 15 minutes. Run `crontab -e` and add:

```cron
*/15 * * * * gh runner-status notify >/dev/null 2>&1
```

If cron can't find `gh`, use its full path (`command -v gh` shows it).

Add `--threshold 3` to only hear about 3 or more offline runners. If every repo lookup fails, you're always told.

## Themes

Press `t` in the dashboard, or:

```bash
gh runner-status theme neon      # dark (default), light, neon
```

<p align="center">
  <img src="images/theme-light.svg" alt="Dashboard in the light theme" width="49%" />
  <img src="images/theme-neon.svg" alt="Dashboard in the neon theme" width="49%" />
</p>

Icons not showing properly? Set `NO_ICONS=1`.

## Tab completion

```bash
echo 'source ~/.local/share/gh/extensions/gh-runner-status/completions/gh-runner-status.bash' >> ~/.bashrc
```

## Performance

This machine's runners are read in one `ps` call every 2 seconds. GitHub is asked every 30 seconds, in the background. With 19 runners listed and none running, that used about 7% of one core on an M1 Max.

To make it lighter still:

```bash
GH_RUNNER_STATUS_TICK=5 gh runner-status watch 60   # redraw every 5s, ask GitHub every 60s
```

## Debug log

```bash
GH_RUNNER_STATUS_DEBUG=1 gh runner-status
```

Events go to `~/.local/state/gh-runner-status/debug.log`.

## Uninstall

```bash
gh extension remove gh-runner-status
```

Your settings stay in `~/.config/gh-runner-status/`. Delete that folder too if you don't want them.

## Files and settings

| File in `~/.config/gh-runner-status/` | Holds |
|---|---|
| `repos` | Your repos, one `OWNER/REPO` per line |
| `hosts` | Names for other machines (optional) |
| `telegram` | Bot token and chat ID (optional) |
| `settings` | Your theme |

| Environment variable | Does |
|---|---|
| `GH_RUNNER_STATUS_THEME` | Theme for this run. Beats the settings file |
| `GH_RUNNER_STATUS_TICK` | Seconds between redraws (default 2) |
| `GH_RUNNER_STATUS_DEBUG=1` | Turns on the debug log |
| `NO_ICONS=1` | Plain text status |
| `GH_NO_EXTENSION_UPDATE_NOTIFIER=1` | Turns off the daily check for new versions |

Runners are found through `~/Library/LaunchAgents/actions.runner.*.plist` on macOS and `actions.runner.*` systemd services on Linux.
