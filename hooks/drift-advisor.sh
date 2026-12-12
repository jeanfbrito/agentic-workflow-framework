#!/usr/bin/env bash
# drift-advisor.sh -- PreToolUse hook on Bash: before a commit, count the commits since the last commit that
# changed the project's outcome.
#
# Tool work can grow into a project of its own while the asked outcome waits. A count of commits since the last
# commit that changed an outcome path shows the drift at the moment of the next commit. At the limit it advises
# (AGENTIC.md § Deliver first): report progress in the user's unit, and ask the user before more tool work.
#
# Opt-in: .claude/outcome-paths in the project, one git pathspec for each line ("#" starts a comment), for example
# "Content/" for game assets or "src/" for a product. Limit: AGENTIC_DRIFT_COMMITS (default 15).
# Skips: subagent calls (agent_id in the payload). Rate limit: one advice per session every 2 hours.

set -u

input=$(cat)
command -v jq >/dev/null 2>&1 || exit 0

[ -n "$(jq -r '.agent_id // empty' <<<"$input" 2>/dev/null)" ] && exit 0

cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null)
grep -Eq '(^|[;&|(]|[[:space:]])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+commit([[:space:]]|$)' <<<"$cmd" || exit 0

dir="${CLAUDE_PROJECT_DIR:-$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)}"
conf="$dir/.claude/outcome-paths"
[ -f "$conf" ] || exit 0
paths=()
while IFS= read -r line || [ -n "$line" ]; do
  line="${line%%#*}"
  line="$(printf '%s' "$line" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
  [ -n "$line" ] && paths+=("$line")
done <"$conf"
[ "${#paths[@]}" -eq 0 ] && exit 0

last=$(git -C "$dir" log -1 --format=%H -- "${paths[@]}" 2>/dev/null)
if [ -n "$last" ]; then
  count=$(git -C "$dir" rev-list --count "$last..HEAD" 2>/dev/null)
else
  count=$(git -C "$dir" rev-list --count HEAD 2>/dev/null)
fi
limit="${AGENTIC_DRIFT_COMMITS:-15}"
[ -n "$count" ] && [ "$count" -ge "$limit" ] || exit 0

session=$(jq -r '.session_id // "none"' <<<"$input" 2>/dev/null)
state_dir="${AGENTIC_STATE_DIR:-${TMPDIR:-/tmp}/agentic-drift-advisor}"
mkdir -p "$state_dir" 2>/dev/null || exit 0
stamp="$state_dir/$session.advised"
now=$(date +%s)
if [ -f "$stamp" ]; then
  prev=$(cat "$stamp" 2>/dev/null || echo 0)
  [ $((now - prev)) -lt 7200 ] && exit 0
fi
echo "$now" >"$stamp"

msg="drift: $count commits since the last commit that changed an outcome path (${paths[*]}, from .claude/outcome-paths). AGENTIC.md § Deliver first: report progress in the user's unit. If these commits are tool work, stop and ask the user before more tool work."
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $m}}'
exit 0
