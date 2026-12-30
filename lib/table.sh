# shellcheck shell=bash
# The runner table.
# Part of gh-runner-status; sourced, not run.

render_table() {
  local rows="$1"
  if [[ -z "$rows" ]]; then
    echo "(no runners found)"
    return
  fi

  # Single jq pass projects each row into TAB-delimited columns; awk
  # handles column-width measurement and ANSI coloring in one stream.
  # Avoids spawning ~5 jq processes per runner (was 500+ for 100 runners).
  local color_enabled=0
  [[ -t 1 || "${TABLE_COLOR:-0}" == "1" ]] && color_enabled=1

  # Status icons add a glanceable signal column that pairs with the
  # text status. Disabled with NO_ICONS=1 for environments that don't
  # render unicode reliably (some CI log viewers, ASCII-only terminals).
  local icons_enabled=1
  [[ "${NO_ICONS:-0}" == "1" ]] && icons_enabled=0

  # Single jq pass projects each row into TAB-delimited columns; awk
  # handles width measurement, color, and MEM/UPTIME formatting in
  # one stream. Avoids per-row jq spawns.
  # Job names come from workflow files, so strip control characters
  # before they reach the terminal.
  jq -rs 'def job_label:
      if (.job // "") == "" then "-"
      else (.job | gsub("[[:cntrl:]]"; "")
            | if length > 40 then .[0:37] + "..." else . end)
        + (if .job_seconds == null then ""
           elif .job_seconds >= 3600 then
             " \(.job_seconds / 3600 | floor)h \(.job_seconds % 3600 / 60 | floor)m"
           elif .job_seconds >= 60 then " \(.job_seconds / 60 | floor)m"
           else " \(.job_seconds)s" end)
      end;
    def used_label:
      if .busy == true then "now"
      elif .last_used == null then "-"
      else ((now - .last_used) | if . < 0 then 0 else . end) as $s
        | if $s < 60 then "just now"
          elif $s < 3600 then "\($s / 60 | floor)m ago"
          elif $s < 86400 then "\($s / 3600 | floor)h ago"
          else "\($s / 86400 | floor)d ago" end
      end;
    .[] |
    [
      (.repo // "?"),
      (.name // .error // "?"),
      (.status // "error"),
      (if .busy == true then "yes" elif .busy == false then "no" else "-" end),
      (.etime // ""),
      (if .cpu_pct != null then ((.cpu_pct | tostring) + "%") else "-" end),
      (.rss_kb // ""),
      (.runner_version // ""),
      (.version_status // ""),
      (if .labels then (.labels | join(",")) else "-" end),
      job_label,
      used_label,
      (.host // "-" | gsub("[[:cntrl:]]"; ""))
    ] | @tsv' <<<"$rows" \
  | awk -F'\t' \
        -v color="$color_enabled" \
        -v icons="$icons_enabled" \
        -v c_ok="${THEME_OK:-}" \
        -v c_err="${THEME_ERR:-}" \
        -v c_warn="${THEME_WARN:-}" \
        -v c_reset="${THEME_RESET:-}" '
    BEGIN { wr=4; wn=4; ws=6; wb=4; wj=3; wl=9; wh=4; wu=6; wc=3; wm=3; wv=7 }
    function fmt_kb(kb) {
      if (kb == "" || kb == 0) return "-"
      if (kb >= 1048576) return sprintf("%.1fG", kb/1048576)
      if (kb >= 1024)    return sprintf("%dM", kb/1024)
      return sprintf("%dK", kb)
    }
    # Compress ps etime ("D-HH:MM:SS" / "HH:MM:SS" / "MM:SS") to
    # human-friendly "5d 2h" / "2h 30m" / "12m".
    function fmt_etime(t) {
      if (t == "") return "-"
      if (split(t, a, "-") == 2) { d = a[1]; rest = a[2] }
      else                       { d = 0;    rest = t }
      n = split(rest, b, ":")
      if (n == 3) { h = b[1]; m = b[2] }
      else if (n == 2) { h = 0; m = b[1] }
      else { h = 0; m = 0 }
      if (d + 0 > 0)  return sprintf("%dd %dh", d, h)
      if (h + 0 > 0)  return sprintf("%dh %dm", h, m)
      return sprintf("%dm", m)
    }
    function fmt_version(v, vs) {
      if (v == "") return "-"
      if (vs == "outdated") return v "*"
      return v
    }
    function icon_for(status) {
      if (!icons) return ""
      if (status == "online")  return "✓"
      if (status == "offline") return "✗"
      if (status == "error")   return "⚠"
      return "•"
    }
    NF < 13 { next }
    {
      $5 = fmt_etime($5)
      $7 = fmt_kb($7)
      $8 = fmt_version($8, $9)
      lines[NR] = $1 "\t" $2 "\t" $3 "\t" $4 "\t" $5 "\t" $6 "\t" $7 "\t" $8 "\t" $10 "\t" $11 "\t" $12 "\t" $13
      if (length($1) > wr) wr = length($1)
      if (length($2) > wn) wn = length($2)
      if (length($3) > ws) ws = length($3)
      if (length($4) > wb) wb = length($4)
      if (length($11) > wj) wj = length($11)
      if (length($12) > wl) wl = length($12)
      if (length($13) > wh) wh = length($13)
      if (length($5) > wu) wu = length($5)
      if (length($6) > wc) wc = length($6)
      if (length($7) > wm) wm = length($7)
      if (length($8) > wv) wv = length($8)
    }
    END {
      hdr_icon = icons ? "  " : ""
      printf "%s%-*s  %-*s  %-*s  %-*s  %-*s  %-*s  %-*s  %-*s  %-*s  %-*s  %-*s  %s\n", \
        hdr_icon, wr, "REPO", wn, "NAME", wh, "HOST", ws, "STATUS", wb, "BUSY", \
        wj, "JOB", wl, "LAST USED", \
        wu, "UPTIME", wc, "CPU", wm, "MEM", wv, "VERSION", "LABELS"
      total = (icons ? 4 : 0) + wr + wn + ws + wb + wj + wl + wh + wu + wc + wm + wv + 32
      for (i = 0; i < total; i++) printf "-"
      printf "\n"
      for (i = 1; i <= NR; i++) {
        split(lines[i], f, "\t")
        c = ""; r = ""
        if (color) {
          r = c_reset
          if (f[3] == "online")       c = c_ok
          else if (f[3] == "offline") c = c_err
          else if (f[3] == "error")   c = c_warn
        }
        ic = icon_for(f[3])
        if (icons) printf "%s%s ", c, ic
        printf "%s%-*s%s  %-*s  %-*s  %s%-*s%s  %-*s  %-*s  %-*s  %-*s  %-*s  %-*s  %s%-*s%s  %s\n", \
          (icons ? r : ""), wr, f[1], "", wn, f[2], wh, f[12], c, ws, f[3], r, \
          wb, f[4], wj, f[10], wl, f[11], wu, f[5], wc, f[6], wm, f[7], \
          (f[8] ~ /\*$/ ? (color ? c_warn : "") : ""), wv, f[8], (f[8] ~ /\*$/ ? r : ""), f[9]
      }
    }'
}
