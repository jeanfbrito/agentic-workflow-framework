#!/usr/bin/env bash
# Push-run advisor — PreToolUse hook on Bash.
#
# A push to a branch starts new CI runs. A workflow with a concurrency group
# cancels the run that is still queued or running, and the new run starts at
# the back of the runner queue. In one session a test-only push cancelled a
# queued signed macOS build that the task was waiting for. This hook lists the
# active runs of the branch before a `git push`, so the push is a decision. It
# never blocks.
#
# Skips: subagent calls (agent_id in the payload), commands that are not
# `git push`, branches without active runs, missing `gh` or `jq`.
# Test seam: PUSH_ADVISOR_RUNS_JSON replaces the `gh run list` output.

set -u

input=$(cat)
command -v jq >/dev/null 2>&1 || exit 0

[ -n "$(jq -r '.agent_id // empty' <<<"$input" 2>/dev/null)" ] && exit 0

cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null)
printf '%s' "$cmd" | grep -Eq '(^|[;&|( ])git( -C [^ ]+)? push( |$)' || exit 0

cwd=$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)
[ -n "$cwd" ] || cwd=$PWD
dir=$(printf '%s' "$cmd" | sed -nE 's/.*git -C ([^ ]+) push.*/\1/p')
[ -n "$dir" ] && cwd=$dir

branch=$(git -C "$cwd" rev-parse --abbrev-ref HEAD 2>/dev/null) || exit 0
# `git push <remote> <src>[:<dst>]` updates <dst>, which can be another branch
# than the current one. Use it only when it is a local branch name: a tag, an
# option value or a redirect falls back to the current branch.
ref=$(printf '%s' "$cmd" | sed -nE 's/.*git( -C [^ ]+)? push(( +-[^ ]*)*) +[^ ;&|<>-][^ ;&|<>]* +([^ ;&|<>-][^ ;&|<>]*).*/\4/p')
ref=${ref##*:}
ref=${ref#+}
ref=${ref#refs/heads/}
if [ -n "$ref" ] && git -C "$cwd" show-ref --verify -q "refs/heads/$ref" 2>/dev/null; then
  branch=$ref
fi
[ -z "$branch" ] || [ "$branch" = "HEAD" ] && exit 0

if [ -n "${PUSH_ADVISOR_RUNS_JSON:-}" ]; then
  runs=$PUSH_ADVISOR_RUNS_JSON
else
  command -v gh >/dev/null 2>&1 || exit 0
  runs=$(cd "$cwd" && GH_PROMPT_DISABLED=1 gh run list -b "$branch" -L 20 \
    --json databaseId,workflowName,status,headSha 2>/dev/null) || exit 0
fi

active=$(jq -r '[.[] | select(.status | test("^(queued|in_progress|waiting|pending|requested)$"))]
  | map("\(.workflowName) #\(.databaseId) (\(.status), \(.headSha[0:9]))") | join("; ")' <<<"$runs" 2>/dev/null)
[ -n "$active" ] || exit 0

msg="push-run: branch $branch has active CI runs: $active. A push can cancel them (workflow concurrency), and the new runs start at the back of the runner queue. If the task still needs one of these results (a signed build, a release package), wait for it before you push, or say in the report that the push cancels it."
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $m}}'
exit 0
