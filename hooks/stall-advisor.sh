#!/usr/bin/env bash
# Stall advisor -- Stop hook: names a background command that looks stuck.
#
# On 2026-12-28 a command hung after 5 s, went to the background at its time limit and stood in the list as "running"
# for more than 4 hours, with no process behind it. No message ever came, so nobody looked.
# At the end of each turn this hook looks at the running shells (`background_tasks` of the payload). One whose output
# file is silent for STALL_MINUTES (5) gets named, once an hour. It never stops anything: a long build can be silent too.
#
# shortcut: it speaks only when a turn ends, so not in a session that nobody uses. Upgrade when that hurts.

set -u

input=$(cat)
command -v jq >/dev/null 2>&1 || exit 0
shells=$(jq -r 'if .stop_hook_active or .agent_id then empty else .background_tasks[]? | select(.type == "shell" and .status == "running") | "\(.id)\t\((.command // .description // "")[0:120] | gsub("[\n\t]"; " "))" end' <<<"$input" 2>/dev/null | tr -d '\r')
[ -n "$shells" ] || exit 0

mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; } # GNU, then BSD (macOS)

state_dir="${AGENTIC_STATE_DIR:-${TMPDIR:-/tmp}/agentic-stall-advisor}"
mkdir -p "$state_dir" 2>/dev/null || exit 0
now=$(date +%s) found=""
while IFS=$'\t' read -r id cmd; do
  [[ "$id" =~ ^[A-Za-z0-9_-]+$ ]] || continue
  # Claude Code writes to <temp folder>/claude on Windows, and to /tmp/claude-<user id> on macOS and Linux.
  out=""
  for f in "${TMPDIR:-/tmp}"/claude*/*/*/tasks/"$id".output /tmp/claude*/*/*/tasks/"$id".output; do
    [ -f "$f" ] && out=$f && break
  done
  [ -n "$out" ] && last=$(mtime "$out") && [ -n "$last" ] || continue
  silent=$(((now - last) / 60))
  [ "$silent" -ge "${STALL_MINUTES:-5}" ] || continue
  stamp="$state_dir/$id.stall"
  [ -f "$stamp" ] && [ $((now - $(cat "$stamp" 2>/dev/null || echo 0))) -lt 3600 ] && continue
  echo "$now" >"$stamp"
  found+="
- $id, silent for $silent min: $cmd (output: $out)"
done <<<"$shells"
[ -n "$found" ] || exit 0

jq -n --arg m "stall: background commands that wrote nothing for a long time:$found
Look at the end of each output and for its process. Stop one with TaskStop only when it is stuck or its result is not needed any more, then its leftover child processes by PID, and tell the user in one line. A command that still works stays: say so, tell the user how much is left, and watch its progress with Monitor." '{hookSpecificOutput: {hookEventName: "Stop", additionalContext: $m}}'
exit 0
