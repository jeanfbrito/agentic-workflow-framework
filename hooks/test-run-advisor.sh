#!/usr/bin/env bash
# Test-run advisor — PostToolUse and PostToolUseFailure hook on Bash.
#
# A test suite or a type check that runs in the foreground blocks the main
# thread. This hook speaks only after a foreground run that was slow: 60 s or
# more. An earlier version ran before each test command. It gave advice 451
# times in 35 days, and 5 of those runs took more than a minute. Advice from a
# PreToolUse hook also reaches the model only after the command has run.
#
# Skips: subagent calls (agent_id in the payload), background runs, commands
# that are not test or type-check runs, and a payload with no duration_ms.
# Rate limit: one advice per session every 10 minutes.

set -u

input=$(cat)
command -v jq >/dev/null 2>&1 || exit 0

ms=$(jq -r 'if .agent_id or .tool_input.run_in_background then 0 else (.duration_ms // 0 | floor) end' <<<"$input" 2>/dev/null | tr -d '\r')
[ "${ms:-0}" -ge 60000 ] 2>/dev/null || exit 0

cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null)
grep -Eq '(^|[;&|( ])(npx |bunx |yarn |pnpm exec )?(jest|vitest|pytest)( |$)|(yarn|npm|pnpm|bun) (run )?test( |$)|playwright test|node --test|go test|cargo test|tsc( [^|;&]*)? --noEmit' <<<"$cmd" || exit 0

session=$(jq -r '.session_id // "none"' <<<"$input" 2>/dev/null)
state_dir="${AGENTIC_STATE_DIR:-${TMPDIR:-/tmp}/agentic-test-run-advisor}"
mkdir -p "$state_dir" 2>/dev/null || exit 0
stamp="$state_dir/$session"
now=$(date +%s)
if [ -f "$stamp" ]; then
  last=$(cat "$stamp" 2>/dev/null || echo 0)
  [ $((now - last)) -lt 600 ] && exit 0
fi
echo "$now" >"$stamp"

event=$(jq -r '.hook_event_name // "PostToolUse"' <<<"$input" 2>/dev/null | tr -d '\r')
msg="test-run: this test or type-check run took $((ms / 1000)) s in the foreground. Start the next run of this command with run_in_background and continue other work, or run only the specs of the changed files. A PASS on the same commit with the same command is still valid. See AGENTIC.md § Completion and evidence."
jq -n --arg m "$msg" --arg e "$event" '{hookSpecificOutput: {hookEventName: $e, additionalContext: $m}}'
exit 0
