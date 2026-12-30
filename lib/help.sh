# shellcheck shell=bash
# Help text for the command line and the dashboard.
# Part of gh-runner-status; sourced, not run.

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

usage() {
  cat <<'EOF'
gh-runner-status — list, control, and alert on self-hosted Actions runners

USAGE:
  gh runner-status [SUBCOMMAND] [ARGS...] [OPTIONS]

SUBCOMMANDS:
  list, status (default)
      Show runner status table across all configured repos. With repos
      passed as args, only those are queried.

  local
      List self-hosted runners installed on the local machine
      (LaunchAgents on macOS, systemd user services on Linux).

  start NAME      Start a local runner by service name.
  stop NAME       Stop a local runner.
  restart NAME    Restart a local runner.
  logs NAME       Tail the most recent stdout/stderr logs.

  remove [OWNER/REPO] NAME [--yes]
      Unregister a runner from GitHub, after confirmation. If it is
      installed here, also uninstalls its service. Keeps its folder.

  last-used [OWNER/REPO...]
      Look up when each runner last ran a job, from recent runs.

  watch [SECONDS]
      Live dashboard. Local stats update every 2s; SECONDS sets how
      often GitHub is polled (default 30s). Arrow keys pick a runner;
      press h inside it for all keys, q to exit.

  notify
      Query all configured repos and send a Telegram alert if any
      runner is offline or errored. Designed for cron / launchd.

  (no args, in a TTY)
      Opens the live dashboard, same as `watch`.

OPTIONS:
  --config FILE   Read repos from FILE (one per line). Default:
                  $XDG_CONFIG_HOME/gh-runner-status/repos
                  or ~/.config/gh-runner-status/repos
  --json          Print raw JSON instead of the table (list/local/stats)
  --threshold N   For `notify`: only alert if N+ runners are offline
                  (default 1)
  -h, --help      Show this message
  --version       Show version

EXAMPLES:
  gh runner-status
  gh runner-status owner/repo-a
  gh runner-status owner/repo-a,owner/repo-b
  gh runner-status --json | jq '.[] | select(.status == "offline")'
  gh runner-status local
  gh runner-status restart actions.runner.owner-repo.runner-1
  gh runner-status notify

HOSTS FILE (optional, ~/.config/gh-runner-status/hosts):
  Names the machine shown in the HOST column. "PATTERN HOST" per line.

      build-mac-*  mac-mini

CONFIG FILE FORMAT:
  Lines beginning with '#' are comments. One "owner/repo" per line.

      owner/repo-a
      owner/repo-b

TELEGRAM (optional, used by `notify`):
  Set in env or in $XDG_CONFIG_HOME/gh-runner-status/telegram:

      TELEGRAM_BOT_TOKEN=123456:ABC...
      TELEGRAM_CHAT_ID=-1001234567890

  Get a bot token from @BotFather; chat ID from @userinfobot.
EOF
}

# ---------------------------------------------------------------------------
# Interactive mode (REPL)
# ---------------------------------------------------------------------------

repl_help() {
  cat <<'EOF'
Dashboard keys (single keystroke):
  up/down, k/j  Select a runner
  i, Enter      Details for the selected runner
  s             Start it        (runners on this machine)
  x             Stop it         (asks first if it is running a job)
  l             Its recent logs
  d             Delete it from GitHub (asks you to type its name)
  g             Update its runner software, if out of date (asks first)

  u             Look up when each runner was last used
  r             Refresh from GitHub now
  c             Command mode: type any command, then Enter
  a             Add a repo (same as c with `add ` pre-filled)
  t             Switch theme
  v             Update this tool, when a new version is out
  h, ?          This help
  q             Quit (or Esc twice)

Commands you can type in command mode (`c` then a line):
  list, status         Show runner status table
  local                Runners on this machine + per-runner metrics
  start NAME           Start a local runner
  stop NAME            Stop a local runner
  restart NAME         Restart a local runner
  logs NAME            Tail recent logs
  info NAME            Detailed view of one runner
  update [--check] [NAME]
                       Upgrade a runner to the latest version. Without
                       NAME, prints a fleet-wide outdated report.
  doctor               Health check across all local runners
  watch [SECONDS]      Auto-refresh interval (default 30s)
  notify               Send Telegram alert if any runner is offline
  add OWNER/REPO       Get registration token + setup instructions
  remove NAME          Unregister a runner (asks to confirm)
  last-used            Look up when each runner last ran a job
  stats                Aggregate fleet view
  help                 This help
  quit                 Exit

Aliases: l/ls=list · r=restart · s=start · x=stop · n=notify ·
         w=watch · a=add

Tip: bare `gh runner-status` opens the dashboard. Pass any subcommand
to run one-shot from your shell (e.g. `gh runner-status doctor`).
EOF
}
