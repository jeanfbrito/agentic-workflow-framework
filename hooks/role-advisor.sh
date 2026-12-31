#!/usr/bin/env bash
# role-advisor.sh -- PreToolUse hook on Agent: when a subagent has no role and no model, name the roles.
#
# A general-purpose agent with no model runs on the model of the session, so a file search costs the same as an
# architecture change. In 30 days of transcripts (2026-12-12), 275 of 294 such calls gave no model. The advice comes
# with the first such call. That agent continues, and the next calls can use a role (AGENTIC.md § Operating mode).
#
# Skips: a call that names a role or a model, and subagent calls (agent_id in the payload).
# Rate limit: one advice per session. Some skills use general-purpose on purpose, to keep the user's model.

set -u

input=$(cat)
command -v jq >/dev/null 2>&1 || exit 0

[ -n "$(jq -r '.agent_id // empty' <<<"$input" 2>/dev/null)" ] && exit 0
[ -n "$(jq -r '.tool_input.model // empty' <<<"$input" 2>/dev/null)" ] && exit 0
case "$(jq -r '.tool_input.subagent_type // ""' <<<"$input" 2>/dev/null | tr -d '\r')" in
  '' | general-purpose | claude) ;;
  *) exit 0 ;;
esac

session=$(jq -r '.session_id // "none"' <<<"$input" 2>/dev/null | tr -d '\r')
state_dir="${AGENTIC_STATE_DIR:-${TMPDIR:-/tmp}/agentic-role-advisor}"
mkdir -p "$state_dir" 2>/dev/null || exit 0
stamp="$state_dir/$session.role"
[ -f "$stamp" ] && exit 0
: >"$stamp"

msg="role: this subagent has no role and no model, so it runs on the model of the session. Let it continue. For the next ones, use the role that fits: finder (locate code), watcher (logs and long jobs), researcher (docs), tester (checks), builder-fast (small, clear fixes and repeated edits), builder-smart (state, async order, several platforms or an open design choice), reviewer (audit or review a diff). Keep general-purpose when the user, a skill or a command asks for it, or when the work needs a tool that no role has."
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $m}}'
exit 0
