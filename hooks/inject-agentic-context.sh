#!/usr/bin/env bash
# inject-agentic-context.sh [part] -- SessionStart hook (plugin install path).
# Marketplace installs cannot add the @AGENTIC.md import to ~/.claude/CLAUDE.md,
# so this hook injects AGENTIC.md into session context via stdout instead.
# No-ops when the shell installer's import is already present -- otherwise the
# framework conventions would load twice.
#
# Claude Code caps the output of one hook at 10,000 characters. It replaces a
# longer output with a file path and a 2,000-character preview. AGENTIC.md fits
# in one part now, and it was longer than the cap before. So plugin.json runs this
# hook one time per part (`part` = 1, 2, 3). The file is cut at `## ` headings, and
# each part holds as many sections as fit in LIMIT bytes. A part number past the
# last part prints nothing. verify.sh proves that the parts join to the full file and that each
# one is under the cap.

set -euo pipefail

if grep -qF '@AGENTIC.md' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/CLAUDE.md" 2>/dev/null; then
  exit 0
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Two passes over the file: the first one gets the size of each section, and
# the second one prints the lines of the sections in the wanted part. Each
# line prints by itself, so no awk has a long string to hold (mawk has a
# limit). LC_ALL=C: length() counts bytes. Bytes are never fewer than
# characters, so a part under `limit` bytes is under the cap.
LC_ALL=C awk -v want="${1:-1}" -v limit=9500 '
  NR == FNR { if (/^## /) n++; size[n] += length($0) + 1; next }
  FNR == 1 { part = 1; n = 0; used = size[0] }
  /^## / {
    n++
    if (used > 0 && used + size[n] > limit) { part++; used = 0 }
    used += size[n]
  }
  part == want
' "$SCRIPT_DIR/../AGENTIC.md" "$SCRIPT_DIR/../AGENTIC.md"
