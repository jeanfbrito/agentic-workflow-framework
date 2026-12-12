#!/usr/bin/env bash
# limit-phrase-advisor.sh -- UserPromptSubmit hook: when the user's message looks like a standing limit, say where
# it goes.
#
# A limit that stays only in the chat is lost at the next compaction or session, and an agent brief can leave it
# out. A line in .claude/limits.md loads in each session (CLAUDE.md imports it) and reaches each subagent
# (subagent-limits.sh). This hook only advises. It skips text that the harness sends (task notifications, agent
# hand-backs), because that text says "Do NOT ..." each time.
#
# Opt-in: a project without .claude/limits.md gets no output.

set -u

input=$(cat)
command -v jq >/dev/null 2>&1 || exit 0

dir="${CLAUDE_PROJECT_DIR:-$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)}"
[ -f "$dir/.claude/limits.md" ] || exit 0

prompt=$(jq -r '.prompt // ""' <<<"$input" 2>/dev/null)
grep -Eq '<task-notification>|\[SYSTEM NOTIFICATION|<agent-message|\[Subagent hand-back\]' <<<"$prompt" && exit 0
grep -Eiq "(^|[^[:alnum:]])(don'?t|do not|never|no more|stop (doing|using|making)|keep [[:alnum:] -]{0,30} ?out|leave [[:alnum:] -]{0,30} ?out|out for now|not for now|without asking)([^[:alnum:]]|$)" <<<"$prompt" || exit 0

msg="limits: this message may set a standing limit. If it does, add one line with the date to .claude/limits.md in this turn. CLAUDE.md loads that file in each session, and subagent-limits.sh gives it to each subagent. Remove a line only when the user lifts the limit."
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: $m}}'
exit 0
