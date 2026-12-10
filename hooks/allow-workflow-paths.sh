#!/usr/bin/env bash
# Windows: make `python3` start a real Python 3 (see agentic-python.sh).
case "${BASH_SOURCE[0]}" in */* | *\\*) _agentic_lib="${BASH_SOURCE[0]%[/\\]*}/agentic-python.sh" ;; *) _agentic_lib=./agentic-python.sh ;; esac
# shellcheck source=hooks/agentic-python.sh
[ -f "$_agentic_lib" ] && . "$_agentic_lib"

# allow-workflow-paths.sh -- PreToolUse hook (plugin install path).
# Marketplace installs cannot pre-grant permission globs in ~/.claude/settings.json,
# so this hook auto-allows Write/Edit on the framework's working paths instead,
# mirroring what install.sh grants:
#   .localdev/workflow/**  and  docs/KNOWN_ISSUES.md
# The path must be inside the project: the session's current folder (payload
# `cwd`) or the folder where the session started (CLAUDE_PROJECT_DIR). Symlinks
# in the written path are resolved first, as the built-in Edit(path) rules do.
# A link that points out of these places gets no decision. This includes a
# project that ships .localdev or docs/KNOWN_ISSUES.md as a link.
# Any other path produces no output, leaving the normal permission flow intact.

set -euo pipefail

python3 -c '
import json, os, sys

try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
if not isinstance(data, dict):
    sys.exit(0)

path = (data.get("tool_input") or {}).get("file_path") or ""
if not path or not isinstance(path, str):
    sys.exit(0)


def real(p):
    return os.path.normcase(os.path.realpath(p))


def inside(child, parent):
    try:
        return child != parent and os.path.commonpath([child, parent]) == parent
    except ValueError:  # Windows: paths on two drives
        return False


cwd = data.get("cwd") or os.getcwd()
target = real(os.path.join(cwd, path))  # realpath also removes ".." segments
# Only the project root is resolved. The rest of an allowed path is fixed
# text: if .localdev or KNOWN_ISSUES.md is a link to another folder, the
# resolved target is not below that text, and the hook gives no decision.
roots = {real(r) for r in (cwd, os.environ.get("CLAUDE_PROJECT_DIR")) if r}
allowed = any(
    inside(target, os.path.normcase(os.path.join(root, ".localdev", "workflow")))
    or target == os.path.normcase(os.path.join(root, "docs", "KNOWN_ISSUES.md"))
    for root in roots
)

if allowed:
    print(json.dumps({
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "allow",
            "permissionDecisionReason": "agentic-workflow-framework working path",
        }
    }))
'
