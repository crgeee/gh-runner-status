# shellcheck shell=bash
# Latest versions of the runner and of this tool, and verified downloads.
# Part of gh-runner-status; sourced, not run.

# Latest Actions Runner release. GitHub publishes new runner releases
# roughly every 1-3 months, so a 12-hour cache is plenty fresh while
# saving ~720 API calls per day per dashboard. Cache lives under
# XDG_CACHE_HOME so it persists across script invocations and survives
# /tmp clears. Writes are atomic (temp + rename).
LATEST_VERSION_TTL_SECONDS="${LATEST_VERSION_TTL_SECONDS:-43200}"  # 12h
# Validate: arithmetic comparison under set -e would crash the whole
# script on a non-integer override. Fall back to the 12h default.
if [[ ! "$LATEST_VERSION_TTL_SECONDS" =~ ^[0-9]+$ ]]; then
  LATEST_VERSION_TTL_SECONDS=43200
fi

_latest_version_cache_path() {
  local base="${XDG_CACHE_HOME:-$HOME/.cache}/gh-runner-status"
  mkdir -p "$base" 2>/dev/null || true
  echo "$base/latest_runner_version"
}

latest_runner_version() {
  local cache
  cache=$(_latest_version_cache_path)
  if [[ -f "$cache" ]]; then
    local mtime now age
    mtime=$(_mtime "$cache")
    now=$(date +%s)
    age=$(( now - ${mtime:-0} ))
    if (( age < LATEST_VERSION_TTL_SECONDS )); then
      cat "$cache"
      return 0
    fi
  fi
  local v
  v=$(gh api repos/actions/runner/releases/latest --jq .tag_name 2>/dev/null | sed 's/^v//')
  if [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    # Atomic write: temp file in the same dir + rename. Concurrent
    # readers see either the old contents or the new ones, never a
    # partial write.
    local tmp
    tmp=$(mktemp "$cache.XXXXXX") || { echo "$v"; return 0; }
    if printf '%s\n' "$v" >"$tmp"; then
      mv -f "$tmp" "$cache" || rm -f "$tmp"
    else
      rm -f "$tmp"
    fi
    echo "$v"
  elif [[ -f "$cache" ]]; then
    cat "$cache"   # stale-but-better-than-nothing
  fi
}

# Download a runner release and check it against the SHA-256 GitHub
# publishes for it. Leaves no file behind unless it matches.
download_runner() {
  local version="$1" tarname="$2" out="$3" want got
  want=$(gh api "repos/actions/runner/releases/tags/v${version}" 2>/dev/null \
    | jq -r --arg n "$tarname" '.assets[] | select(.name == $n) | .digest // ""' 2>/dev/null) || want=""
  if [[ ! "$want" =~ ^sha256:[0-9a-f]{64}$ ]]; then
    echo "error: GitHub gave no checksum for $tarname; not installing it" >&2
    return 1
  fi
  if ! curl -fsSL --proto '=https' --proto-redir '=https' \
      "https://github.com/actions/runner/releases/download/v${version}/${tarname}" -o "$out"; then
    echo "error: download failed" >&2
    rm -f "$out"
    return 1
  fi
  if command -v sha256sum >/dev/null 2>&1; then got=$(sha256sum <"$out")
  else got=$(shasum -a 256 <"$out"); fi
  if [[ "sha256:${got%% *}" != "$want" ]]; then
    echo "error: checksum mismatch for $tarname; not installing it" >&2
    rm -f "$out"
    return 1
  fi
}

# Print the newest released version of this tool if it is newer than the
# one running, or nothing. GitHub is asked at most once a day; the answer
# is kept on disk. Fails if there is no answer.
newer_tool_version() {
  local v="" cache="${XDG_CACHE_HOME:-$HOME/.cache}/gh-runner-status/latest_tool_version"
  if [[ -f "$cache" ]] && (( $(date +%s) - $(_mtime "$cache") < 86400 )); then
    v=$(cat "$cache")
  else
    v=$(gh api repos/crgeee/gh-runner-status/releases/latest --jq .tag_name 2>/dev/null) || return 1
    v="${v#v}"
    mkdir -p "${cache%/*}" && printf '%s\n' "$v" >"$cache.$$" && mv -f "$cache.$$" "$cache" || true
  fi
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  if _version_older "$VERSION" "$v"; then echo "$v"; fi
}

# Is version $1 older than $2?
_version_older() {
  awk -v cur="$1" -v new="$2" 'BEGIN {
    split(new, a, "."); split(cur, b, ".")
    for (i = 1; i <= 3; i++) if (a[i] + 0 != b[i] + 0) exit !(a[i] + 0 > b[i] + 0)
    exit 1
  }'
}

# Return "ok"|"outdated"|"unknown" by comparing installed vs latest.
runner_version_status() {
  local installed="$1"
  local latest
  latest=$(latest_runner_version)
  if [[ -z "$installed" || -z "$latest" ]]; then
    echo "unknown"
  elif _version_older "$installed" "$latest"; then
    echo "outdated"
  else
    echo "ok"
  fi
}
