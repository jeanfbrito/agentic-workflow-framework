#!/usr/bin/env bash
# limit-phrase-advisor.sh -- UserPromptSubmit hook: when the user's message looks like a standing limit, say where
# it goes.
#
# A limit that stays only in the chat is lost at the next compaction or session, and an agent brief can leave it
# out. Claude Code loads .claude/rules/limits.md in each session, and the file reaches each subagent
# (subagent-limits.sh). This hook only advises. It skips text that the harness sends (task notifications, agent
# hand-backs), because that text says "Do NOT ..." each time.
#
# A negative is a limit only as an order: "dont mention X", "just dont nudge it", "nao mexe nisso". It starts its
# clause, and its verb is not one of need, want, have, know and so on ("we dont need w11", "the chip dont merge").
# Each pattern is English or Portuguese.
#
# Rate limit: one advice per session for the same text. A loop sends its prompt again in each cycle (48 times in one
# session, 2026-12-30).
#
# Opt-in: a project without .claude/rules/limits.md, or .claude/limits.md from before 2026-12-23, gets no output.

set -u

input=$(cat)
command -v jq >/dev/null 2>&1 || exit 0

dir="${CLAUDE_PROJECT_DIR:-$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)}"
file=".claude/rules/limits.md"
[ -f "$dir/$file" ] || file=".claude/limits.md"
[ -f "$dir/$file" ] || exit 0

prompt=$(jq -r '.prompt // ""' <<<"$input" 2>/dev/null)
grep -Eq '<task-notification>|\[SYSTEM NOTIFICATION|<agent-message|\[Subagent hand-back\]' <<<"$prompt" && exit 0
start='(^|[.,;:!?)][[:space:]]+|(^|[[:space:]])(and|but|so|then|just|please|ok|yes|e|mas|entao|então|só|so|por favor)[[:space:]]+)'
end='([^[:alnum:]]|$)'
state='(need|want|have|know|think|get|care|like|see|appear|work|worry|mind|happen|exist|seem|look|matter)'
verb_pt='(mex[ae]|fa[zc]|faça|us[ae]|cri[ae]|apag[ae]|remov[ae]|mud[ae]|alter[ae]|mand[ae]|envi[ae]|post[ae]|public[ae]|commit[ae]?|coloc[ae]|coloque|põe|toc[ae]|toque|rod[ae]|abr[ae]|mencion[ae]|cit[ae]|fal[ae]|escrev[ae]|adicion[ae]|inclu[ai]|copi[ae]|export[ae]|instal[ae]|reinici[ae]|fech[ae]|merge|mergeia|deix[ae])'
# An order that starts its clause. The verb list for "dont" is a list of exclusions, so it needs a second grep.
order=$(grep -Eio "$start(don['’]?t|do not|never)[[:space:]]+[[:alpha:]]+" <<<"$prompt" | grep -Eiv "[[:space:]]$state\$")
[ -n "$order" ] ||
  grep -Eiq "$start(não|nao|nunca|jamais)[[:space:]]+$verb_pt$end" <<<"$prompt" ||
  grep -Eiq "(^|[^[:alnum:]])(no more|stop (doing|using|making)|keep [[:alnum:] -]{0,30} ?out|leave [[:alnum:] -]{0,30} ?out|out for now|not for now|without asking|par[ae] de [[:alpha:]]+r|deix[ae] [[:alnum:] -]{0,30} ?(de )?fora|sem (me )?(perguntar|pedir|avisar))$end" <<<"$prompt" ||
  exit 0

session=$(jq -r '.session_id // "none"' <<<"$input" 2>/dev/null)
state_dir="${AGENTIC_STATE_DIR:-${TMPDIR:-/tmp}/agentic-limit-phrase-advisor}"
stamp="$state_dir/$session.$(cksum <<<"$prompt" | tr -d ' ').limit"
[ -f "$stamp" ] && exit 0
mkdir -p "$state_dir" 2>/dev/null && : >"$stamp"

msg="limits: this message may set a standing limit. If it does, add one line with the date to $file in this turn. subagent-limits.sh gives that file to each subagent. Remove a line only when the user lifts the limit."
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: $m}}'
exit 0
