#!/usr/bin/env bash
# drift-advisor.sh -- PostToolUse hook on Bash: after a commit, count the commits since the last commit that
# changed the project's outcome.
#
# Tool work can grow into a project of its own while the asked outcome waits. A count of commits since the last
# commit that changed an outcome path shows the drift. At the limit it advises (AGENTIC.md § Deliver first): report
# progress in the user's unit, and ask the user before more tool work. It runs after the commit, so a commit that
# changes an outcome path resets the count and gets no advice.
#
# Opt-in: .claude/outcome-paths in the project, one git pathspec for each line ("#" starts a comment), for example
# "Content/" for game assets or "src/" for a product. Limit: AGENTIC_DRIFT_COMMITS (default 15).
# The count is for the checkout that got the commit: `git -C <path>`, then `cd <path>`, then the session's folder. A
# linked worktree without its own outcome-paths file uses the file of the main checkout.
# Skips: subagent calls (agent_id in the payload). Rate limit: one advice per session every 2 hours.
# shortcut: a path with spaces or a variable is not read from the command. The session's folder is used then.

set -u

input=$(cat)
command -v jq >/dev/null 2>&1 || exit 0

[ -n "$(jq -r '.agent_id // empty' <<<"$input" 2>/dev/null)" ] && exit 0

cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null)
grep -Eq '(^|[;&|(]|[[:space:]])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+commit([[:space:]]|$)' <<<"$cmd" || exit 0

cwd=$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null | tr -d '\r') # jq on Windows can end a line with CR LF
cwd="${cwd:-${CLAUDE_PROJECT_DIR:-$PWD}}"
dir=$cwd
# A relative `cd` is ignored: the payload folder is read after the command, so it already has that move.
for at in \
  "$(sed -nE 's/^[[:space:]]*cd[[:space:]]+([\"'\'']?([~/]|[A-Za-z]:)[^[:space:];&|]*).*/\1/p' <<<"$cmd" | head -n 1)" \
  "$(sed -nE 's/.*git[[:space:]]+-C[[:space:]]+([^[:space:]]+)[[:space:]]+commit.*/\1/p' <<<"$cmd" | head -n 1)"; do
  at="${at%[\"\']}"
  at="${at#[\"\']}"
  # shellcheck disable=SC2088  # the literal "~/" of the command text
  case "$at" in
    '') continue ;;
    '~/'*) at="$HOME/${at#\~/}" ;;
    /* | [A-Za-z]:*) ;;
    *) at="$dir/$at" ;;
  esac
  [ -d "$at" ] && dir=$at
done
root=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || exit 0

conf="$root/.claude/outcome-paths"
if [ ! -f "$conf" ]; then
  main=$(git -C "$root" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
  conf="$main/.claude/outcome-paths"
fi
[ -f "$conf" ] || exit 0
paths=()
while IFS= read -r line || [ -n "$line" ]; do
  line="${line%%#*}"
  line="$(printf '%s' "$line" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
  [ -n "$line" ] && paths+=("$line")
done <"$conf"
[ "${#paths[@]}" -eq 0 ] && exit 0

last=$(git -C "$root" log -1 --format=%H -- "${paths[@]}" 2>/dev/null)
if [ -n "$last" ]; then
  count=$(git -C "$root" rev-list --count "$last..HEAD" 2>/dev/null)
else
  count=$(git -C "$root" rev-list --count HEAD 2>/dev/null)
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
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $m}}'
exit 0
