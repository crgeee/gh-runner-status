# gh-runner-status

[![CI](https://github.com/crgeee/gh-runner-status/actions/workflows/ci.yml/badge.svg)](https://github.com/crgeee/gh-runner-status/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

**See what your self-hosted GitHub Actions runners are doing, live.** One screen for every repo and machine.

<p align="center">
  <img src="docs/images/dashboard.svg" alt="Live dashboard showing seven runners, the jobs three of them are running, a CPU trend, and one runner selected" width="100%" />
</p>

## Start here

**1. Install** (macOS or Linux)

```bash
brew install gh jq        # Linux: apt-get install -y gh jq
gh auth login
gh extension install crgeee/gh-runner-status
```

**2. Add a repo** you're an admin of

```bash
mkdir -p ~/.config/gh-runner-status
echo "OWNER/REPO" >> ~/.config/gh-runner-status/repos
```

**3. Open it**

```bash
gh runner-status
```

Press `h` for help, `q` to quit. **That's all you need.**

> **Just looking?** Try it with made-up runners, no GitHub access needed:
> ```bash
> git clone https://github.com/crgeee/gh-runner-status && bash gh-runner-status/docs/demo.sh
> ```

## I want to…

| I want to… | Run this |
|---|---|
| Watch everything live | `gh runner-status` |
| See the list once | `gh runner-status list` |
| Find runners nobody uses | `gh runner-status last-used` |
| Start or stop a runner | `gh runner-status start NAME` / `stop NAME` |
| See a runner's logs | `gh runner-status logs NAME` |
| Set up a new runner here | `gh runner-status setup OWNER/REPO` |
| Delete a runner | `gh runner-status remove NAME` |
| Find out what's wrong | `gh runner-status doctor` |
| Update old runners | `gh runner-status update` |
| Get a Telegram alert | `gh runner-status notify` ([set it up](docs/guide.md#telegram-alerts)) |

**Start, stop, logs and update only work on the machine the runner lives on.**

## Dashboard keys

Pick a runner with `↑` `↓`, then press one key.

| Key | Does |
|---|---|
| `i` | Details |
| `s` / `x` | Start / stop |
| `l` | Logs |
| `d` | Delete (you type its name first) |
| `g` | Update, if it's out of date (asks first) |
| `r` | Refresh now |
| `h` | All the other keys |
| `q` | Quit |

## Something's wrong

| You see | Do this |
|---|---|
| `no fleet configured yet` | Do step 2 above |
| `could not fetch runner status` | Run `gh auth status` |
| A repo shows an error | Check the spelling, and that you're an admin of it |
| Runners offline after a reboot | Run `gh runner-status doctor` |
| `no local runner matching` | That runner is on another machine. Run it there |
| Anything else | [Turn on the debug log](docs/guide.md#debug-log) |

## Updating

When a new version is out, the dashboard says so. Press `v`. Or run:

```bash
gh extension upgrade gh-runner-status
```

## More

- **[Guide](docs/guide.md)**: what each column means, setup options, alerts, themes, tab completion
- **[For bots and scripts](AGENTS.md)**: JSON output, exit codes, what's safe to run
- **[Contributing](CONTRIBUTING.md)**
- **[Security](SECURITY.md)**: please report problems privately
- **[MIT license](LICENSE)**
