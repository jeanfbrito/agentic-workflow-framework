#!/usr/bin/env bash
# Windows shell guard -- PreToolUse hook on Bash and PowerShell. Silent on macOS and Linux.
#
# Three faults of the agent shell on Windows that a written rule did not stop (2026-12-12):
# 1. `python -` reads its script from stdin. Nothing feeds stdin there, so it waits forever. The hook denies the call.
# 2. `ln -s` in Git Bash copies the target and exits 0: an installed skill became a copy. The hook gives advice.
# 3. Git Bash changes an argument that starts with `/` for a Windows program, a search pattern too:
#    rg -l '/Game/X/' looked for 'C:/Program Files/Git/Game/X/' and found 0 files. The hook gives advice.
# The advice skips subagents.

set -u

input=$(cat)
case "${OSTYPE:-}" in msys* | cygwin* | win32*) ;; *) exit 0 ;; esac
command -v jq >/dev/null 2>&1 || exit 0

# The text of a heredoc is data (the same filter as in poll-advisor.sh).
cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null | tr -d '\r' | awk '
  end != "" { if ($0 == end) end = ""; next }
  { print }
  match($0, /<<-?[ ]*["\047]?[A-Za-z_]+/) { end = substr($0, RSTART, RLENGTH); gsub(/[^A-Za-z_]/, "", end) }')
[ -n "$cmd" ] || exit 0

# A heredoc, a `<` redirect or a pipe into python feeds stdin and passes.
bare=$(awk '
  { line = held $0; held = "" }
  line ~ /\|[ \t]*$/ { held = line " "; next }
  { n = split(line, part, /;|&&|\|\|/); for (i = 1; i <= n; i++) print part[i] }' <<<"$cmd" |
  grep -E '(^|[[:space:]])([^[:space:]]*[\\/])?(python[0-9.]*|py)(\.exe)?"?([[:space:]]+-[A-Za-z][^[:space:]]*([[:space:]]+(utf8|[A-Za-z0-9_.]+=[^[:space:]]+))?)*[[:space:]]+-([[:space:]]|$)' |
  grep -v '<' | grep -Ev '\|[[:space:]]*[^[:space:]]*py' | head -1)
if [ -n "$bare" ]; then
  jq -n --arg c "${bare:0:80}" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: "`\($c)` reads a script from stdin, and stdin is empty here, so it waits forever. Write the code to a .py file in the scratchpad and run that file, or feed stdin with a heredoc."}}'
  exit 0
fi

[ "$(jq -r 'if .agent_id or .tool_name == "PowerShell" then "skip" else "" end' <<<"$input" 2>/dev/null | tr -d '\r')" = skip ] && exit 0
tips=""
if grep -Eq '(^|[;&|([:space:]])ln[[:space:]]+-s' <<<"$cmd" && ! grep -q 'winsymlinks:nativestrict' <<<"$cmd"; then
  # shellcheck disable=SC2016 # the backticks are text for the agent
  tips+=' `ln -s` in Git Bash makes a copy and exits 0. Use `MSYS=winsymlinks:nativestrict ln -s ...`, then check with `ls -la` that the result is a link.'
fi
# A real path (/c/..., /tmp/...) must be changed, so it gets no advice.
if ! grep -Eq 'MSYS_NO_PATHCONV=1|MSYS2_ARG_CONV_EXCL' <<<"$cmd" &&
  grep -oE "(^|[;&|([:space:]])(rg|node|python[0-9.]*|py|[^[:space:]]*/py)(\.exe)?[[:space:]]([^;&|]*[[:space:]])?['\"]?/[A-Za-z][^[:space:]'\"]*" <<<"$cmd" |
  grep -oE "[[:space:]]['\"]?/[A-Za-z][^[:space:]'\"]*" |
    grep -Evq "^[[:space:]]['\"]?/([A-Za-z]|tmp|dev|proc|usr|bin|etc|home|mnt|mingw64)(/|$)"; then
  # shellcheck disable=SC2016
  tips+=' An argument that starts with "/" goes to a Windows program, and Git Bash changes it to C:/Program Files/Git/... (a search pattern too). Put `MSYS_NO_PATHCONV=1` before the command.'
fi
[ -n "$tips" ] && jq -n --arg m "windows-shell:$tips" '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $m}}'
exit 0
