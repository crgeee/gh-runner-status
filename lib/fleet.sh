# shellcheck shell=bash
# Runner data: GitHub API, local processes, last used and hosts.
# Part of gh-runner-status; sourced, not run.

# ---------------------------------------------------------------------------
# Remote: fetch runners via gh API
# ---------------------------------------------------------------------------

fetch_runners() {
  # Repo is validated upstream; this function may run in a backgrounded
  # subshell where `exit` wouldn't propagate, so we don't re-validate here.
  local repo="$1"
  local response
  if ! response=$(gh api "repos/${repo}/actions/runners" --paginate 2>&1); then
    # Surface the error inline so the user sees it; do not crash the
    # whole run on one bad repo.
    jq -nc --arg repo "$repo" --arg err "$response" \
      '{repo: $repo, error: ($err | gsub("[[:cntrl:]]+"; " "))}'
    return
  fi
  # Whoever registers a runner picks its name and labels, so drop control
  # characters before they can reach a terminal.
  jq -c --arg repo "$repo" \
    'def clean: if type == "string" then gsub("[[:cntrl:]]"; "") else . end;
     if .runners then .runners[] | {repo: $repo, name: (.name | clean), status: (.status | clean), busy,
       os: (.os | clean),
       labels: [.labels[].name | clean], runner_version: (.version | clean)}
     else {repo: $repo, error: "unexpected API response"} end' \
    <<<"$response"
}

# Runner stats come in two speeds:
#   slow — GitHub state plus per-install facts (version, last use, host)
#   live — CPU, memory, uptime and current job, from ONE `ps` snapshot
# so the dashboard can redraw every couple of seconds without spawning
# processes per runner or waiting on the network.

# Epoch mtime of a file (BSD stat, then GNU stat).
# GNU form first: on Linux `stat -f` means something else and prints junk.
_mtime() {
  stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || true
}

# Slow half, local: tag rows for runners installed on this machine.
enrich_with_local_meta() {
  local rows label dir version log used meta=""
  rows=$(cat)
  [[ -z "$rows" ]] && return 0
  while IFS= read -r label; do
    [[ -z "$label" ]] && continue
    dir=$(local_runner_install_dir "$label")
    version=$(local_runner_version "$label")
    # One Worker log per job; its last write is when the job ended.
    used=""
    if [[ -n "$dir" ]]; then
      log=$(find "$dir/_diag/" -maxdepth 1 -name 'Worker_*.log' 2>/dev/null | sort | tail -1 || true)
      [[ -n "$log" ]] && used=$(_mtime "$log")
    fi
    meta+="${label}"$'\t'"${dir}"$'\t'"${version}"$'\t'"$(runner_version_status "$version")"$'\t'"${used}"$'\n'
  done < <(list_local_runners 2>/dev/null || true)
  # What is installed here beats the version GitHub saw last.
  jq -c --arg meta "$meta" --arg latest "$(latest_runner_version)" '
    def nums: split(".") | map(tonumber? // 0);
    ($meta | split("\n") | map(select(. != "") | split("\t")
      | {key: .[0], value: ({local: true, install_dir: .[1],
          last_used: (.[4] | tonumber? // null)}
          + (if .[2] == "" then {} else {runner_version: .[2], version_status: .[3]} end))})
      | from_entries) as $m
    | (if .error then . else .version_status =
         (if (.runner_version // "") == "" or $latest == "" then "unknown"
          elif (.runner_version | nums) < ($latest | nums) then "outdated"
          else "ok" end) end)
      + ($m["actions.runner.\(.repo // "" | gsub("/"; "-")).\(.name // "")"] // {})
  ' <<<"$rows"
}

# Sum a `ps` listing (pid ppid etime pcpu rss command...) into one TSV
# line per runner install: dir, etime, cpu, rss, tree size, worker pid,
# worker seconds. A runner's root is its runsvc.sh or Runner.Listener.
_summarize_ps() {
  awk '
    function secs(t,   a, b, n, i, d, x) {
      d = 0; if (split(t, a, "-") == 2) { d = a[1]; t = a[2] }
      n = split(t, b, ":"); x = 0
      for (i = 1; i <= n; i++) x = x * 60 + b[i]
      return d * 86400 + x
    }
    {
      pid = $1; pp[pid] = $2; et[pid] = $3; cpu[pid] = $4; rss[pid] = $5
      c = $0
      sub(/^[ \t]*[^ \t]+[ \t]+[^ \t]+[ \t]+[^ \t]+[ \t]+[^ \t]+[ \t]+[^ \t]+[ \t]+/, "", c)
      if (c ~ /^[^ ]*bash \/.*\/runsvc\.sh$/) {
        sub(/^[^ ]*bash /, "", c); sub(/\/runsvc\.sh$/, "", c); root[pid] = c
      } else if (c ~ /^\/.*\/bin[^\/]*\/Runner\.Listener( |$)/) {
        sub(/\/bin[^\/]*\/Runner\.Listener.*$/, "", c); root[pid] = c
      } else if (c ~ /^\/.*\/Runner\.Worker( spawnclient|$)/) worker[pid] = 1
    }
    END {
      for (pid in pp) {
        q = pid; hops = 0
        while (!(q in root) && (q in pp) && q > 1 && hops++ < 64) q = pp[q]
        if (!(q in root)) continue
        d = root[q]
        n[d]++; sc[d] += cpu[pid]; sr[d] += rss[pid]
        if (pid in root) { x = secs(et[pid]); if (!(d in up) || x > up[d]) { up[d] = x; ue[d] = et[pid] } }
        if (pid in worker) { wp[d] = pid; ws[d] = secs(et[pid]) }
      }
      for (d in n) printf "%s\t%s\t%.1f\t%d\t%d\t%s\t%s\n", d, ue[d], sc[d], sr[d], n[d], wp[d], ws[d]
    }'
}

# Job name from a runner's newest listener log. Log names embed a UTC
# timestamp, so a name sort is chronological. Trailing slash: _diag may
# be a symlink to another volume.
_job_name_from_log() {
  local log
  log=$(find "$1/_diag/" -maxdepth 1 -name 'Runner_*.log' 2>/dev/null | sort | tail -1 || true)
  [[ -z "$log" ]] && return 0
  awk '
    /WRITE LINE: .*: Running job: /    { sub(/.*: Running job: /, ""); job = $0 }
    /WRITE LINE: .* completed with result: / { job = "" }
    END { sub(/\r$/, "", job); gsub(/\t/, " ", job); print job }' "$log" 2>/dev/null || true
}

# Refresh LIVE_TSV (one line per running local install). Sets globals
# rather than printing so the job-name cache survives between ticks: the
# log is read once per job, not once per redraw.
LIVE_TSV=""
JOB_NAME_CACHE=$'\n'
_live_snapshot() {
  local summary dir etime cpu rss tree wpid wsecs name rest cache=$'\n'
  summary=$({ ps -axwwo pid=,ppid=,etime=,pcpu=,rss=,command= 2>/dev/null || true; } | _summarize_ps)
  LIVE_TSV=""
  while IFS= read -r rest; do
    [[ -z "$rest" ]] && continue
    # Tab is IFS whitespace, so `read` would merge empty fields; the
    # only optional ones (worker pid/seconds) are last.
    IFS=$'\t' read -r dir etime cpu rss tree wpid wsecs <<<"$rest"
    name=""
    if [[ -n "$wpid" ]]; then
      if [[ "$JOB_NAME_CACHE" == *$'\n'"$wpid"$'\t'* ]]; then
        name="${JOB_NAME_CACHE#*$'\n'"$wpid"$'\t'}"
        name="${name%%$'\n'*}"
      else
        name=$(_job_name_from_log "$dir")
      fi
      [[ -n "$name" ]] && cache+="$wpid"$'\t'"$name"$'\n'
      name="${name:-(unknown job)}"
    fi
    LIVE_TSV+="$dir"$'\t'"$etime"$'\t'"$cpu"$'\t'"$rss"$'\t'"$tree"$'\t'"$wsecs"$'\t'"$name"$'\n'
  done <<<"$summary"
  JOB_NAME_CACHE="$cache"
}

# Live half: overlay LIVE_TSV on rows from stdin. $1 is the age of the
# rows in seconds, used to keep remote job timers moving. With $2 set to
# "sorted", busy runners come first and offline ones last.
# Local processes outrank GitHub's status, which lags.
apply_live() {
  jq -cn --arg live "$LIVE_TSV" --argjson age "${1:-0}" --arg mode "${2:-}" '
    ($live | split("\n") | map(select(. != "") | split("\t")
      | {key: .[0], value: {etime: .[1], cpu_pct: (.[2] | tonumber),
          rss_kb: (.[3] | tonumber),
          jobs_active: ([(.[4] | tonumber) - 3, 0] | max),
          busy: (.[6] != ""),
          job: (if .[6] == "" then null else .[6] end),
          job_seconds: (.[5] | tonumber? // null)}})
      | from_entries) as $m
    | [inputs
       | if .local == true then
           ($m[.install_dir // ""]) as $l
           | if $l then . + $l
             else . + {status: (if .status == "online" then "offline" else .status end),
                       busy: false, cpu_pct: null, rss_kb: null, jobs_active: null,
                       etime: null, job: null, job_seconds: null} end
         elif .job_seconds != null then .job_seconds += $age
         else . end]
    | if $mode == "sorted" then
        sort_by(if .busy == true then 0 elif .status == "online" then 1
                elif .error then 2 else 3 end)
      else . end
    | .[]'
}

# Name the job on busy runners that local inspection couldn't cover
# (i.e. runners on other machines). Makes no API calls unless there is
# at least one such runner; any API failure leaves the job blank.
enrich_with_remote_jobs() {
  local rows repos repo ids id jobs_file
  rows=$(cat)
  [[ -z "$rows" ]] && return 0
  repos=$(jq -rs '[.[] | select(.busy == true and .local != true) | .repo]
                  | unique | .[]' <<<"$rows")
  if [[ -z "$repos" ]]; then
    printf '%s\n' "$rows"
    return 0
  fi
  jobs_file=$(mktemp)
  while IFS= read -r repo; do
    ids=$(gh api "repos/${repo}/actions/runs?status=in_progress&per_page=20" 2>/dev/null \
      | jq -r '.workflow_runs[]?.id' 2>/dev/null || true)
    [[ -z "$ids" ]] && continue
    while IFS= read -r id; do
      { gh api "repos/${repo}/actions/runs/${id}/jobs?per_page=100" </dev/null 2>/dev/null || true; } \
        | jq -c --arg repo "$repo" '.jobs[]?
            | select(.status == "in_progress" and .runner_name != null)
            | {repo: $repo, runner: .runner_name, job: .name,
               job_seconds: ((now - (.started_at | fromdateiso8601)) | floor
                             | if . < 0 then 0 else . end)}' \
          2>/dev/null >>"$jobs_file" || true
    done <<<"$ids"
  done <<<"$repos"
  jq -c --slurpfile jobs "$jobs_file" '
    . as $r
    | if .busy == true and .local != true then
        (first($jobs[] | select(.repo == $r.repo and .runner == $r.name)) // null) as $j
        | if $j then . + {job: $j.job, job_seconds: $j.job_seconds} else . end
      else . end' <<<"$rows"
  rm -f "$jobs_file"
}

# ---------------------------------------------------------------------------
# Last used
# ---------------------------------------------------------------------------
# GitHub has no "last used" field. Runners on this machine answer from
# their own logs. For the rest we remember every time one is seen busy,
# and `last-used` backfills from recent workflow runs.

_last_used_path() {
  echo "${XDG_CACHE_HOME:-$HOME/.cache}/gh-runner-status/last-used.tsv"
}

# Merge "repo<TAB>name<TAB>epoch" lines from stdin, keeping the newest.
_last_used_merge() {
  local new f tmp
  new=$(cat)
  [[ -z "$new" ]] && return 0
  f=$(_last_used_path)
  mkdir -p "$(dirname "$f")" 2>/dev/null || return 0
  tmp=$(mktemp "${f}.XXXXXX" 2>/dev/null) || return 0
  { cat "$f" 2>/dev/null || true; printf '%s\n' "$new"; } | awk -F'\t' '
    NF == 3 && $3 ~ /^[0-9]+$/ { k = $1 "\t" $2; if ($3 + 0 > m[k] + 0) m[k] = $3 }
    END { for (k in m) print k "\t" m[k] }' >"$tmp" && mv "$tmp" "$f"
}

enrich_with_last_used() {
  local rows cache
  rows=$(cat)
  [[ -z "$rows" ]] && return 0
  jq -r 'select(.busy == true and .local != true and .name)
         | [.repo, .name, (now | floor)] | @tsv' <<<"$rows" | _last_used_merge
  cache=$(cat "$(_last_used_path)" 2>/dev/null || true)
  jq -c --arg cache "$cache" '
    ($cache | split("\n") | map(split("\t") | select(length == 3)
      | {key: "\(.[0])\t\(.[1])", value: (.[2] | tonumber)}) | from_entries) as $c
    | $c["\(.repo)\t\(.name)"] as $seen
    | . + {last_used: ([.last_used, $seen] | map(select(. != null)) | max)}' <<<"$rows"
}

# Walk recent workflow runs, newest first, until every runner in the
# repo has been seen or the run limit is reached.
scan_last_used() {
  local repo="$1" limit="${2:-100}" names ids dir id n=0 found="" missing runs since
  names=$(gh api "repos/${repo}/actions/runners" --paginate 2>/dev/null \
    | jq -r '.runners[]?.name' 2>/dev/null || true)
  [[ -z "$names" ]] && { echo "$repo: no runners found" >&2; return 0; }
  runs=$(gh api "repos/${repo}/actions/runs?status=completed&per_page=${limit}" 2>/dev/null \
    | jq -r '.workflow_runs[]? | "\(.id) \(.created_at // "" | .[0:10])"' 2>/dev/null || true)
  ids=$(awk '{print $1}' <<<"$runs")
  since=$(awk 'END {print $2}' <<<"$runs")
  missing="$names"
  dir=$(mktemp -d)
  while IFS= read -r id; do
    [[ -z "$id" ]] && continue
    gh api "repos/${repo}/actions/runs/${id}/jobs?per_page=100" </dev/null >"$dir/$id" 2>/dev/null &
    n=$((n + 1))
    (( n % 8 == 0 )) || continue
    wait
    found=$(jq -r '.jobs[]?.runner_name // empty' "$dir"/* 2>/dev/null | sort -u || true)
    missing=$(grep -vxF -f <(printf '%s\n' "${found:-/}") <<<"$names" || true)
    [[ -z "$missing" ]] && break
  done <<<"$ids"
  wait
  if (( n > 0 )); then
    found=$(jq -r '.jobs[]?.runner_name // empty' "$dir"/* 2>/dev/null | sort -u || true)
    missing=$(grep -vxF -f <(printf '%s\n' "${found:-/}") <<<"$names" || true)
    { jq -r --arg repo "$repo" --arg names "$names" '
        ($names | split("\n")) as $n
        | .jobs[]? | select(.completed_at != null and .runner_name != null)
        | select(.runner_name as $r | $n | index($r))
        | [$repo, .runner_name, (.completed_at | fromdateiso8601)] | @tsv' \
        "$dir"/* 2>/dev/null || true; } | _last_used_merge
  fi
  rm -rf "$dir"
  echo "$repo: checked $n recent runs" >&2
  if [[ -n "$missing" ]]; then
    echo "  no jobs since ${since:-then}: $(paste -sd, - <<<"$missing" | sed 's/,/, /g')" >&2
  fi
}

# ---------------------------------------------------------------------------
# Hosts
# ---------------------------------------------------------------------------
# GitHub doesn't report which machine a runner lives on. Installs found
# here get this machine's name; others come from an optional file of
# "PATTERN HOST" lines (shell globs, first match wins).
enrich_with_hosts() {
  local rows file here name host pat map=""
  rows=$(cat)
  [[ -z "$rows" ]] && return 0
  file="$(config_dir)/hosts"
  here=${HOSTNAME%%.*}
  if [[ -f "$file" ]]; then
    while IFS= read -r name; do
      while read -r pat host || [[ -n "$pat" ]]; do
        [[ -z "$pat" || "$pat" == \#* ]] && continue
        # shellcheck disable=SC2053 # the pattern is meant to glob
        if [[ "$name" == $pat ]]; then map+="$name"$'\t'"$host"$'\n'; break; fi
      done <"$file"
    done < <(jq -r '.name // empty' <<<"$rows")
  fi
  jq -c --arg map "$map" --arg here "${here:-this machine}" '
    ($map | split("\n") | map(split("\t") | select(length == 2)
      | {key: .[0], value: .[1]}) | from_entries) as $h
    | . + {host: ($h[.name // ""] // (if .local == true then $here else null end))}' <<<"$rows"
}

# Slow half: everything except live process stats.
collect_base_rows() {
  local repos=("$@") repo dir i=0 f
  for repo in "${repos[@]}"; do
    validate_repo "$repo" || return 1
  done
  dir=$(mktemp -d)
  for repo in "${repos[@]}"; do
    fetch_runners "$repo" >"$dir/$i" &
    i=$((i + 1))
  done
  wait
  for f in "$dir"/*; do
    [[ -s "$f" ]] || continue
    cat "$f"
    echo
  done | enrich_with_local_meta | enrich_with_remote_jobs \
       | enrich_with_last_used | enrich_with_hosts
  rm -rf "$dir"
}

# One-shot view: newline-delimited JSON, one row per runner.
collect_remote_runners() {
  local rows
  rows=$(collect_base_rows "$@") || return 1
  [[ -z "$rows" ]] && return 0
  _live_snapshot
  apply_live <<<"$rows"
}
