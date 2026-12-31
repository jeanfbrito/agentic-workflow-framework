#!/usr/bin/env bash
# Poll advisor -- PostToolUse and PostToolUseFailure hook on Bash.
#
# An agent that waits with `sleep` or an `until` loop holds its turn, and it sees the end late. In 21 h of one project
# (2026-12-27) 220 such calls took 5.4 h, 194 of them by subagents, with the rule against it in CLAUDE.md.
# This hook speaks after a call with a `sleep` at a command position that took 20 s or more. It also speaks when the
# main agent held its turn for 2 minutes with any other command, because the user saw no progress. It never blocks.
#
# Unlike the other advisors it speaks to subagents too: they do most of the polling.
# Skips: background runs, a payload with no duration_ms. Rate limit: one advice per agent every 10 minutes.

set -u

input=$(cat)
command -v jq >/dev/null 2>&1 || exit 0

ms=$(jq -r 'if .tool_input.run_in_background then 0 else (.duration_ms // 0 | floor) end' <<<"$input" 2>/dev/null | tr -d '\r')
[ "${ms:-0}" -ge 20000 ] 2>/dev/null || exit 0

# The text of a heredoc is data: a script that is written to a file can hold a sleep.
cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null | tr -d '\r' | awk '
  end != "" { if ($0 == end) end = ""; next }
  { print }
  match($0, /<<-?[ ]*["\047]?[A-Za-z_]+/) { end = substr($0, RSTART, RLENGTH); gsub(/[^A-Za-z_]/, "", end) }')
grep -Eq '(^|[;&|({]|[^[:alnum:]_](do|then|else))[[:space:]]*sleep[[:space:]]+[0-9$]' <<<"$cmd" && what="waited with sleep for up to"

who=$(jq -r '"\(.session_id // "none")-\(.agent_id // "main")"' <<<"$input" 2>/dev/null | tr -d '\r')
if [ -z "${what:-}" ]; then
  [ "${who##*-}" = main ] && [ "$ms" -ge 120000 ] || exit 0
  what="held the turn, with no progress for the user, for"
fi
state_dir="${AGENTIC_STATE_DIR:-${TMPDIR:-/tmp}/agentic-poll-advisor}"
mkdir -p "$state_dir" 2>/dev/null || exit 0
stamp="$state_dir/$who.poll"
now=$(date +%s)
[ -f "$stamp" ] && [ $((now - $(cat "$stamp" 2>/dev/null || echo 0))) -lt 600 ] && exit 0
echo "$now" >"$stamp"

if [ "${who##*-}" = main ]; then
  how="Start the command with run_in_background and go on with other work or end your turn: a message wakes you when it ends. For more than 2 minutes use Monitor, with a line for each step or every 3 minutes: done/total, elapsed, time left, and each failure."
else
  how="Run the command itself in the foreground with a timeout of up to 600000 ms: the call returns the moment it ends. When it runs in the background already, do other work or end your turn: you go on when it ends."
fi
event=$(jq -r '.hook_event_name // "PostToolUse"' <<<"$input" 2>/dev/null | tr -d '\r')
jq -n --arg m "poll: this call $what $((ms / 1000)) s. $how" --arg e "$event" '{hookSpecificOutput: {hookEventName: $e, additionalContext: $m}}'
exit 0
