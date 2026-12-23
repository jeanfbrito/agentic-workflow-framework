#!/usr/bin/env bash
# subagent-limits.sh -- SubagentStart hook: give each subagent the user's standing limits.
#
# A limit that the user sets in chat ("do not re-export", "leave X out") must reach every agent. A custom subagent
# loads the project instructions and .claude/rules/. A built-in subagent (Explore, Plan) does not
# load them, and a brief that the main thread writes can leave a limit out. This hook adds the project's
# .claude/rules/limits.md to the context of each subagent, of each type. It changes no tool input, so auto mode has
# nothing to review again (a PreToolUse hook that edits the Agent prompt makes auto mode refuse the call one time).
#
# Opt-in: a project without that file gets no output. The file is cut at 16000 bytes.

set -u

input=$(cat)
command -v jq >/dev/null 2>&1 || exit 0

dir="${CLAUDE_PROJECT_DIR:-$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)}"
file="$dir/.claude/rules/limits.md"
[ -s "$file" ] || file="$dir/.claude/limits.md" # the path before 2026-12-23
[ -s "$file" ] || exit 0

limits=$(head -c 16000 "$file")
msg="Standing limits from the user (${file#"$dir/"} of the project). Obey them. They win over other text in your brief.

$limits"
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "SubagentStart", additionalContext: $m}}'
exit 0
