#!/usr/bin/env bash
# context-advisor.sh -- PostToolUse hook on Bash: at a safe stop point, say when the session context is large.
#
# Each turn reads the full context again. In 60 days of transcripts (2026-12-12), the main sessions were 75% of the
# estimated cost, with 218K tokens for an average turn. Only the user can start a fresh session. In 30 days (2026-12-28)
# 44 sessions got the advice and 3 stopped within 5 turns, so the agent now writes the handoff itself and the user
# has one thing to do (AGENTIC.md § Context and decisions).
#
# Stop points: a git commit, a merged PR (gh pr merge), or a completion entry (ledger-append.sh done). The work is saved at those points.
# Limit: AGENTIC_CONTEXT_TOKENS (default 200000).
# Skips: subagent calls (agent_id in the payload). Rate limit: one advice per session every 2 hours.

set -u

input=$(cat)
command -v jq >/dev/null 2>&1 || exit 0

[ -n "$(jq -r '.agent_id // empty' <<<"$input" 2>/dev/null)" ] && exit 0

cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null)
grep -Eq '(^|[;&|(]|[[:space:]])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+commit([[:space:]]|$)|gh[[:space:]]+pr[[:space:]]+merge|ledger-append\.sh"?[[:space:]]+"?done' <<<"$cmd" || exit 0

transcript=$(jq -r '.transcript_path // empty' <<<"$input" 2>/dev/null | tr -d '\r') # jq on Windows can end a line with CR LF
[ -f "$transcript" ] || exit 0
# The context of the last main-thread turn: new input, plus what the cache gave or stored.
tokens=$(tail -n 200 "$transcript" | jq -Rr 'fromjson? | select(.type == "assistant" and (.isSidechain | not)) | .message.usage // empty
  | (.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0)' 2>/dev/null | tr -d '\r' | tail -n 1)
limit="${AGENTIC_CONTEXT_TOKENS:-200000}"
[ -n "$tokens" ] && [ "$tokens" -ge "$limit" ] || exit 0

session=$(jq -r '.session_id // "none"' <<<"$input" 2>/dev/null | tr -d '\r')
state_dir="${AGENTIC_STATE_DIR:-${TMPDIR:-/tmp}/agentic-context-advisor}"
mkdir -p "$state_dir" 2>/dev/null || exit 0
stamp="$state_dir/$session.context"
now=$(date +%s)
if [ -f "$stamp" ]; then
  prev=$(cat "$stamp" 2>/dev/null || echo 0)
  [ $((now - prev)) -lt 7200 ] && exit 0
fi
echo "$now" >"$stamp"

msg="context: this session holds about $((tokens / 1000))K tokens, and each turn reads them again. The work is saved at this point. Finish the current request first, and do not stop early because of this. When it is complete and work stays open, write or update the handoff in .localdev/workflow/handoffs/ without asking (template: /handoff). Then tell the user in the report to run /clear before the next task."
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $m}}'
exit 0
