#!/usr/bin/env bash
# Windows: make `python3` start a real Python 3 (see agentic-python.sh).
case "${BASH_SOURCE[0]}" in */* | *\\*) _agentic_dir="${BASH_SOURCE[0]%[/\\]*}" ;; *) _agentic_dir=. ;; esac
# shellcheck source=hooks/agentic-python.sh
[ -f "$_agentic_dir/agentic-python.sh" ] && . "$_agentic_dir/agentic-python.sh"

# harness-leak-advisor.sh -- PreToolUse hook on Edit, Write, MultiEdit and Bash.
# It starts the harness-leak scanner in hook mode. The scanner gives advice
# when a change names a personal tool in a shared repository, and it never
# blocks. This wrapper exists for Windows: a settings.json command that calls
# `python3` directly gets the Microsoft Store alias there, which fails on
# every tool call.

SCRIPT="$_agentic_dir/../skills/harness-leak-review/scripts/harness_leaks.py"
[ -f "$SCRIPT" ] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0
python3 "$SCRIPT" --hook 2>/dev/null || true
exit 0
