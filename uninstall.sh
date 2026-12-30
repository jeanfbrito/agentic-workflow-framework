#!/usr/bin/env bash
# uninstall.sh -- Agentic Workflow Framework global uninstaller
# Removes the framework files and skill folders from the Claude config folder
# (~/.claude, or CLAUDE_CONFIG_DIR when set), the @AGENTIC.md import from
# CLAUDE.md, and the framework's hook entries and permission globs from
# settings.json. The hooks of other tools stay: scripts/agentic-settings.py
# removes an entry only when its command names a hook file in that folder.
# Does NOT remove the agents/, commands/, hooks/ or skills/ folders -- they
# may contain non-framework files.
#
# Default: surgical strip of framework-added lines/entries only -- preserves
# anything you added to CLAUDE.md / settings.json after installing.
# --restore-backup: wholesale-restore CLAUDE.md and settings.json from the
#   pre-install backup snapshot (if present), discarding ALL edits made
#   since install -- framework or not. Use only for a full revert.

set -euo pipefail
shopt -s nullglob

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---------------------------------------------------------------------------
# 1. Confirmation
# ---------------------------------------------------------------------------

YES=0
RESTORE_BACKUP=0
for arg in "$@"; do
  case "$arg" in
    --yes|-y) YES=1 ;;
    --restore-backup) RESTORE_BACKUP=1 ;;
    --help|-h)
      echo "Usage: ./uninstall.sh [--yes|-y] [--restore-backup]"
      echo ""
      echo "  --yes, -y          Skip the confirmation prompt."
      echo "  --restore-backup   Put back the CLAUDE.md and settings.json that were there"
      echo "                     before the first install. Every later edit is lost."
      echo "  CLAUDE_CONFIG_DIR, when set, is the install folder in place of ~/.claude."
      exit 0
      ;;
    *)
      echo "ERROR: unknown option: $arg (see ./uninstall.sh --help)" >&2
      exit 2
      ;;
  esac
done

# Windows: defines `python3` when only `python` or `py` is a real Python 3.
# shellcheck source=hooks/agentic-python.sh
. "$SCRIPT_DIR/hooks/agentic-python.sh"

if ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 8))' >/dev/null 2>&1; then
  echo "ERROR: Python 3.8 or later is required, and none was found." >&2
  exit 1
fi

# The Claude Code config folder (see install.sh).
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SETTINGS_TOOL="$SCRIPT_DIR/scripts/agentic-settings.py"
SETTINGS_JSON="$CLAUDE_DIR/settings.json"
SETTINGS_NAMED_BACKUP="$SETTINGS_JSON.bak.agentic-workflow-framework"

if [ "$YES" -eq 0 ]; then
  printf 'Remove Agentic Workflow Framework from %s/? (y/N) ' "$CLAUDE_DIR"
  read -r REPLY
  case "$REPLY" in
    y|Y|yes|YES|Yes) ;;
    *) echo "Uninstall cancelled."; exit 0 ;;
  esac
fi

# Stop before any change when settings.json cannot be patched (invalid JSON).
# A restore from the backup does not read the current file.
if [ "$RESTORE_BACKUP" -eq 0 ] || [ ! -f "$SETTINGS_NAMED_BACKUP" ]; then
  python3 "$SETTINGS_TOOL" check "$SETTINGS_JSON"
fi

echo "Uninstalling Agentic Workflow Framework..."

# ---------------------------------------------------------------------------
# 2. Remove framework files
#    The lists come from the repo folders, as in install.sh, so removals stay
#    in sync with the installer without a manual edit here.
# ---------------------------------------------------------------------------

REMOVED=()
SKIPPED=()

remove_file() {
  local f="$1"
  # -L: a link whose target is gone (the clone moved) is still an installed file.
  if [ -f "$f" ] || [ -L "$f" ]; then
    rm -f "$f"
    REMOVED+=("$f")
  else
    SKIPPED+=("$f")
  fi
}

remove_file "$CLAUDE_DIR/AGENTIC.md"
for agent_src in "$SCRIPT_DIR"/agents/*.md; do
  remove_file "$CLAUDE_DIR/agents/$(basename "$agent_src")"
done
for cmd_src in "$SCRIPT_DIR"/commands/*.md; do
  remove_file "$CLAUDE_DIR/commands/$(basename "$cmd_src")"
done
for hook_src in "$SCRIPT_DIR/hooks"/*.sh "$SCRIPT_DIR/hooks"/*.cjs "$SCRIPT_DIR/scripts/ledger-append.sh"; do
  remove_file "$CLAUDE_DIR/hooks/$(basename "$hook_src")"
done
rm -f "$CLAUDE_DIR/hooks/push-run-advisor.sh" # removed in 0.7.0
rm -f "$CLAUDE_DIR/hooks/gitnexus-scope.cjs"   # removed after 0.14.0
rm -f "$CLAUDE_DIR/hooks/drift-advisor.sh"     # removed after 0.15.1
rm -f "$CLAUDE_DIR/hooks/orchestrator.sh" "$CLAUDE_DIR/agents/builder-trivial.md" # removed after 0.7.0
# Saved Python path (Windows only; see hooks/agentic-python.sh).
remove_file "$CLAUDE_DIR/.agentic-python"
# Removed after 0.9.0, so the loop over skills/*/ below does not find it.
if grep -qx personal-engineering-rules "$CLAUDE_DIR/skills/.agentic-framework-skills" 2>/dev/null; then
  rm -rf "$CLAUDE_DIR/skills/personal-engineering-rules"
fi
# The skill review's personal config (agentic-config.json) and history
# (agentic-state/) stay, so a reinstall keeps them.
remove_file "$CLAUDE_DIR/skills/.agentic-framework-skills"

# ---------------------------------------------------------------------------
# 2b. Remove framework skill dirs (names from the repo's skills/*/)
# ---------------------------------------------------------------------------

REMOVED_SKILLS=()

for skill_src in "$SCRIPT_DIR/skills"/*/; do
  skill_name="$(basename "$skill_src")"
  # No trailing slash: for a link install, `rm -rf` then removes the link and
  # not the skill folder of the clone.
  skill_dst="$CLAUDE_DIR/skills/$skill_name"
  if [ -d "$skill_dst" ] || [ -L "$skill_dst" ]; then
    rm -rf "$skill_dst"
    REMOVED_SKILLS+=("$skill_name")
  fi
done

# ---------------------------------------------------------------------------
# 3. Strip @AGENTIC.md from CLAUDE.md
#    Default: surgical strip of the import line only -- preserves anything
#    added to CLAUDE.md after install. --restore-backup wholesale-restores
#    the pre-install snapshot instead (destroys later edits).
# ---------------------------------------------------------------------------

CLAUDE_MD="$CLAUDE_DIR/CLAUDE.md"
CLAUDE_MD_NAMED_BACKUP="$CLAUDE_MD.bak.agentic-workflow-framework"
CLAUDE_MD_ACTION=""

if [ "$RESTORE_BACKUP" -eq 1 ] && [ -f "$CLAUDE_MD_NAMED_BACKUP" ]; then
  # Restore from the original pre-installation snapshot (--restore-backup)
  cp "$CLAUDE_MD_NAMED_BACKUP" "$CLAUDE_MD"
  rm "$CLAUDE_MD_NAMED_BACKUP"
  CLAUDE_MD_ACTION="restored from named backup and removed $CLAUDE_MD_NAMED_BACKUP (--restore-backup)"
elif [ ! -f "$CLAUDE_MD" ]; then
  CLAUDE_MD_ACTION="CLAUDE.md not found -- nothing to do"
elif grep -qF '@AGENTIC.md' "$CLAUDE_MD"; then
  # Surgical strip -- use python3 for portability (BSD sed and GNU sed differ on in-place flags).
  python3 - "$CLAUDE_MD" <<'PYEOF'
import sys
path = sys.argv[1]
# newline="": keep the line endings of the file (Windows text mode changes them).
with open(path, encoding="utf-8", newline="") as fh:
    lines = fh.readlines()
filtered = [l for l in lines if l.rstrip('\r\n') != '@AGENTIC.md']
# Collapse consecutive blank lines that may have been left behind
out = []
prev_blank = False
for l in filtered:
    is_blank = l.strip() == ''
    if is_blank and prev_blank:
        continue
    out.append(l)
    prev_blank = is_blank
with open(path, 'w', encoding="utf-8", newline="") as fh:
    fh.writelines(out)
PYEOF
  CLAUDE_MD_ACTION="stripped @AGENTIC.md line"
  if [ -f "$CLAUDE_MD_NAMED_BACKUP" ]; then
    CLAUDE_MD_ACTION="$CLAUDE_MD_ACTION (backup preserved at $CLAUDE_MD_NAMED_BACKUP -- rerun with --restore-backup to revert fully)"
  fi
else
  CLAUDE_MD_ACTION="@AGENTIC.md line not found -- nothing to strip"
fi

# ---------------------------------------------------------------------------
# 4. Strip hook entries from settings.json
#    Default: surgical strip of framework hook entries + permission globs
#    only -- preserves anything added to settings.json after install.
#    --restore-backup wholesale-restores the pre-install snapshot instead
#    (destroys later edits).
# ---------------------------------------------------------------------------

if [ "$RESTORE_BACKUP" -eq 1 ] && [ -f "$SETTINGS_NAMED_BACKUP" ]; then
  # Restore from the original pre-installation snapshot (--restore-backup)
  cp "$SETTINGS_NAMED_BACKUP" "$SETTINGS_JSON"
  rm "$SETTINGS_NAMED_BACKUP"
  SETTINGS_ACTION="restored from named backup and removed $SETTINGS_NAMED_BACKUP (--restore-backup)"
else
  # The folder is compared with text in settings.json, so Windows needs its native form.
  SETTINGS_ACTION=$(python3 "$SETTINGS_TOOL" uninstall "$SETTINGS_JSON" "$(agentic_native_path "$CLAUDE_DIR")")
  if [ -f "$SETTINGS_NAMED_BACKUP" ]; then
    SETTINGS_ACTION="$SETTINGS_ACTION (backup preserved at $SETTINGS_NAMED_BACKUP -- rerun with --restore-backup to revert fully)"
  fi
fi

# ---------------------------------------------------------------------------
# 5. Summary
# ---------------------------------------------------------------------------

echo ""
echo "--- Summary ---"
echo ""

echo "Files removed (${#REMOVED[@]}):"
# bash 3.2 (macOS) with `set -u` fails on "${REMOVED[@]}" when the array is
# empty, which is the case when nothing was installed.
for f in ${REMOVED[@]+"${REMOVED[@]}"}; do
  echo "  $f"
done

if [ "${#SKIPPED[@]}" -gt 0 ]; then
  echo ""
  echo "Files not found (already absent):"
  for f in "${SKIPPED[@]}"; do
    echo "  $f"
  done
fi

echo ""
if [ "${#REMOVED_SKILLS[@]}" -gt 0 ]; then
  echo "Skills removed (${#REMOVED_SKILLS[@]}):"
  for s in "${REMOVED_SKILLS[@]}"; do
    echo "  $CLAUDE_DIR/skills/$s"
  done
else
  echo "Skills: none found to remove"
fi

echo ""
echo "CLAUDE.md: $CLAUDE_MD_ACTION"
echo "settings.json: $SETTINGS_ACTION"
echo ""
echo "Uninstall complete. The agents/, commands/, hooks/ and skills/ folders in"
echo "$CLAUDE_DIR/ were not removed (they may contain non-framework files)."
