#!/usr/bin/env bash
# install.sh -- Agentic Workflow Framework global installer
# Idempotent: safe to re-run; overwrites framework files, preserves existing
# CLAUDE.md content. scripts/agentic-settings.py patches settings.json: it
# replaces this framework's own hook entries, matched by the hook path in the
# Claude config folder, and it does not touch the entries of other tools.
# Agents, commands, hook files and skills install by loops over the repo
# folders -- a new file needs no installer edit.
# permissions.allow is patched: stale .claude/mytasks globs are removed, framework
# .localdev/workflow and docs/KNOWN_ISSUES.md globs are added (no duplicates).
# CLAUDE_CONFIG_DIR, when set, is the install folder in place of ~/.claude.

set -euo pipefail
shopt -s nullglob

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---------------------------------------------------------------------------
# 1. Confirmation
# ---------------------------------------------------------------------------

YES=0
LINK=1   # Default: symlink into this clone, so a git pull updates the install.
WIKI_DIR=""
for arg in "$@"; do
  case "$arg" in
    --yes|-y) YES=1 ;;
    --link)   LINK=1 ;;
    --copy)   LINK=0 ;;
    --wiki-dir=*) WIKI_DIR="${arg#--wiki-dir=}" ;;
    --help|-h)
      echo "Usage: ./install.sh [--yes|-y] [--copy] [--wiki-dir=PATH]"
      echo ""
      echo "  --yes, -y         Skip the confirmation prompt."
      echo "  (default)         Symlink framework files into this clone. A git pull or"
      echo "                    a branch switch in the clone changes the install."
      echo "                    Windows: needs Developer Mode (Settings > System >"
      echo "                    For developers)."
      echo "  --copy            Copy the files. The install does not follow the clone,"
      echo "                    and Windows does not need Developer Mode."
      echo "  --link            Accepted for older scripts. Same as the default."
      echo "  --wiki-dir=PATH   Folder for wiki pages (an Obsidian vault or any folder"
      echo "                    of Markdown notes). Saved in ~/.claude/agentic-config.json."
      echo "  CLAUDE_CONFIG_DIR, when set, is the install folder in place of ~/.claude."
      exit 0
      ;;
    *)
      # A typing error such as --coppy must not become a default link install.
      echo "ERROR: unknown option: $arg (see ./install.sh --help)" >&2
      exit 2
      ;;
  esac
done

# The Claude Code config folder: settings.json, CLAUDE.md, hooks and skills.
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"

if [ "$YES" -eq 0 ]; then
  printf 'Install Agentic Workflow Framework globally to %s/? (y/N) ' "$CLAUDE_DIR"
  read -r REPLY
  case "$REPLY" in
    y|Y|yes|YES|Yes) ;;
    *) echo "Installation cancelled."; exit 0 ;;
  esac
fi

echo "Installing Agentic Workflow Framework..."

# Windows: defines `python3` when only `python` or `py` is a real Python 3.
# macOS and Linux: no change.
# shellcheck source=hooks/agentic-python.sh
. "$SCRIPT_DIR/hooks/agentic-python.sh"

# Tool check. Each missing tool gives one MISSING line with the command that
# installs it, so an agent that runs this script can install it. A program that
# is on PATH but does not start counts as missing. A missing required tool stops
# the install before it changes anything. The summary lists the optional ones.
install_with() { # <package> <winget id>
  if agentic_is_windows; then echo "winget install $2 (then open a new terminal)"
  elif command -v brew >/dev/null 2>&1; then echo "brew install $1"
  elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y $1"
  elif command -v dnf >/dev/null 2>&1; then echo "sudo dnf install -y $1"
  else echo "install the package $1 with your package manager"
  fi
}
REQUIRED_MISSING=""
OPTIONAL_MISSING=""
python3 -c 'import sys; sys.exit(sys.version_info < (3, 8))' >/dev/null 2>&1 ||
  REQUIRED_MISSING+="  MISSING python3, version 3.8 or later: $(install_with python3 Python.Python.3.12)"$'\n'
git --version >/dev/null 2>&1 ||
  REQUIRED_MISSING+="  MISSING git: $(install_with git Git.Git)"$'\n'
jq --version >/dev/null 2>&1 ||
  OPTIONAL_MISSING+="  MISSING jq, and most of the advisor hooks stay silent without it: $(install_with jq jqlang.jq)"$'\n'
if [ -n "$REQUIRED_MISSING" ]; then
  echo "ERROR: a required tool is missing. Nothing was changed. Install it and run this script again." >&2
  printf '%s' "$REQUIRED_MISSING$OPTIONAL_MISSING" >&2
  if agentic_is_windows; then
    echo "  The Microsoft Store 'python3' alias is not a real Python. Turn it off in" >&2
    echo "  Settings > Apps > Advanced app settings > App execution aliases." >&2
  fi
  exit 1
fi

SETTINGS_TOOL="$SCRIPT_DIR/scripts/agentic-settings.py"
SETTINGS_JSON="$CLAUDE_DIR/settings.json"
# Stop before any change when settings.json cannot be patched (invalid JSON).
python3 "$SETTINGS_TOOL" check "$SETTINGS_JSON"

# Windows: Git Bash `ln -s` makes a COPY with no warning unless it is told to
# make a real symlink (winsymlinks:nativestrict). A real symlink needs
# Developer Mode, so the default link install on Windows requires it. This
# check runs before the installer changes anything, and it stops with the steps
# to turn it on. --copy makes no symlinks and does not need Developer Mode.
# macOS and Linux use plain `ln -sfn`.
if agentic_is_windows; then
  export MSYS="${MSYS:+$MSYS }winsymlinks:nativestrict"
  export CYGWIN="${CYGWIN:+$CYGWIN }winsymlinks:nativestrict"
fi

require_windows_symlinks() {
  local probe
  probe=$(mktemp -d)
  if ! ln -s "$probe" "$probe/link" 2>/dev/null; then
    rm -rf "$probe"
    echo "ERROR: the link install on Windows needs Developer Mode, which lets you make symlinks." >&2
    echo "  1. Open Settings > System > For developers and turn on Developer Mode." >&2
    echo "  2. Open a new Git Bash and run ./install.sh again." >&2
    echo "  Or run ./install.sh --copy: files are copied, and Developer Mode is not needed." >&2
    exit 1
  fi
  rm -f "$probe/link"
  rm -rf "$probe"
}

if [ "$LINK" -eq 1 ] && agentic_is_windows; then
  require_windows_symlinks
fi

# ---------------------------------------------------------------------------
# 2. Directories
# ---------------------------------------------------------------------------

mkdir -p "$CLAUDE_DIR/agents" "$CLAUDE_DIR/commands" "$CLAUDE_DIR/hooks" "$CLAUDE_DIR/skills"

# ---------------------------------------------------------------------------
# 3. Copy (or link) framework files
# ---------------------------------------------------------------------------

link_path() {
  ln -sfn "$1" "$2"
}

CORE_COUNT=0
install_file() {
  local src="$1"
  local dst="$2"
  if [ "$LINK" -eq 1 ]; then
    link_path "$src" "$dst"
  else
    # An earlier link install left a link to this same file, and `cp` onto
    # that link fails ("are identical"). Remove the old entry first.
    rm -f "$dst"
    cp "$src" "$dst"
  fi
  CORE_COUNT=$((CORE_COUNT + 1))
}

install_file "$SCRIPT_DIR/AGENTIC.md" "$CLAUDE_DIR/AGENTIC.md"

# Agents, commands and hook files install dynamically -- a new file in the repo
# needs no installer edit, just a re-run. A hook that settings.json must run
# also needs a row in scripts/agentic-settings.py.
for agent_src in "$SCRIPT_DIR/agents"/*.md; do
  install_file "$agent_src" "$CLAUDE_DIR/agents/$(basename "$agent_src")"
done
for cmd_src in "$SCRIPT_DIR/commands"/*.md; do
  install_file "$cmd_src" "$CLAUDE_DIR/commands/$(basename "$cmd_src")"
done
# No chmod: `cp` keeps the executable bit, and settings.json starts each hook
# through `bash`.
for hook_src in "$SCRIPT_DIR/hooks"/*.sh "$SCRIPT_DIR/scripts/ledger-append.sh"; do
  install_file "$hook_src" "$CLAUDE_DIR/hooks/$(basename "$hook_src")"
done
rm -f "$CLAUDE_DIR/hooks/push-run-advisor.sh" # removed in 0.7.0: its advice came after the push
rm -f "$CLAUDE_DIR/hooks/orchestrator.sh"     # removed: AGENTIC.md already loads in each session
rm -f "$CLAUDE_DIR/hooks/gitnexus-scope.cjs"   # removed after 0.14.0: GitNexus left the framework
rm -f "$CLAUDE_DIR/hooks/drift-advisor.sh"     # removed after 0.15.1: no project turned it on
rm -f "$CLAUDE_DIR/agents/builder-trivial.md" # removed: merged into builder-fast
# Removed after 0.9.0: reviewer.md holds its module rules. The manifest of the last install proves that the folder is ours.
if grep -qx personal-engineering-rules "$CLAUDE_DIR/skills/.agentic-framework-skills" 2>/dev/null; then
  rm -rf "$CLAUDE_DIR/skills/personal-engineering-rules"
fi

# ---------------------------------------------------------------------------
# 3b. Skills -- dynamic install (loop over skills/*/)
#     Adding a new skills/<name>/ to the repo automatically installs it here.
# ---------------------------------------------------------------------------

INSTALLED_SKILLS=()

for skill_src in "$SCRIPT_DIR/skills"/*/; do
  [ -d "$skill_src" ] || continue
  skill_src="${skill_src%/}"
  skill_name="$(basename "$skill_src")"
  # No trailing slash: when the old entry is a link, only the link goes.
  rm -rf "${CLAUDE_DIR:?}/skills/$skill_name"
  if [ "$LINK" -eq 1 ]; then
    link_path "$skill_src" "$CLAUDE_DIR/skills/$skill_name"
  else
    cp -R "$skill_src" "$CLAUDE_DIR/skills/$skill_name"
  fi
  INSTALLED_SKILLS+=("$skill_name")
done

# The weekly skill review reads this manifest to tell framework skills and
# commands from the user's own.
{
  for s in "${INSTALLED_SKILLS[@]}"; do echo "$s"; done
  for cmd_src in "$SCRIPT_DIR/commands"/*.md; do basename "$cmd_src" .md; done
} > "$CLAUDE_DIR/skills/.agentic-framework-skills"

# ---------------------------------------------------------------------------
# 5. CLAUDE.md -- backup + ensure @AGENTIC.md import line
# ---------------------------------------------------------------------------

CLAUDE_MD="$CLAUDE_DIR/CLAUDE.md"
CLAUDE_MD_BACKUP="$CLAUDE_MD.bak.agentic-workflow-framework"

if [ -f "$CLAUDE_MD" ] && [ ! -f "$CLAUDE_MD_BACKUP" ]; then
  cp "$CLAUDE_MD" "$CLAUDE_MD_BACKUP"
fi

if [ -f "$CLAUDE_MD" ]; then
  if ! grep -qF '@AGENTIC.md' "$CLAUDE_MD"; then
    printf '\n@AGENTIC.md\n' >> "$CLAUDE_MD"
    CLAUDE_MD_ACTION="appended @AGENTIC.md line"
  else
    CLAUDE_MD_ACTION="skipped -- @AGENTIC.md already present"
  fi
else
  printf '@AGENTIC.md\n' > "$CLAUDE_MD"
  CLAUDE_MD_ACTION="created with @AGENTIC.md line"
fi

# ---------------------------------------------------------------------------
# 6. settings.json -- backup + patch via scripts/agentic-settings.py
# ---------------------------------------------------------------------------

SETTINGS_BACKUP="$SETTINGS_JSON.bak.agentic-workflow-framework"

if [ -f "$SETTINGS_JSON" ] && [ ! -f "$SETTINGS_BACKUP" ]; then
  cp "$SETTINGS_JSON" "$SETTINGS_BACKUP"
fi

# The hook entries and the permission globs are in scripts/agentic-settings.py.
# The folder goes into settings.json as text, so Windows needs its native form.
SETTINGS_SUMMARY=$(python3 "$SETTINGS_TOOL" install "$SETTINGS_JSON" "$(agentic_native_path "$CLAUDE_DIR")")

# ---------------------------------------------------------------------------
# 6b. Wiki folder -- personal config for the weekly skill review.
#     Asked once. A reinstall keeps the saved value.
# ---------------------------------------------------------------------------

SKILL_REVIEW="$CLAUDE_DIR/skills/skill-review/scripts/skill_review.py"
WIKI_ACTION="kept"
if [ -z "$WIKI_DIR" ] && [ "$YES" -eq 0 ] \
   && python3 "$SKILL_REVIEW" config | grep -q '"wiki_dir": null'; then
  printf 'Wiki folder for the notes Claude writes to teach you (blank to skip): '
  read -r WIKI_DIR
fi
if [ -n "$WIKI_DIR" ]; then
  if python3 "$SKILL_REVIEW" config --wiki-dir "$WIKI_DIR" >/dev/null; then
    WIKI_ACTION="set to $WIKI_DIR"
  else
    WIKI_ACTION="NOT set: $WIKI_DIR is not a directory"
  fi
fi

# ---------------------------------------------------------------------------
# 7. Verification
# ---------------------------------------------------------------------------

echo ""
echo "--- Verification ---"
if bash "$SCRIPT_DIR/verify.sh"; then
  ALL_PASS=0
else
  ALL_PASS=1
fi

# ---------------------------------------------------------------------------
# 8. Summary
# ---------------------------------------------------------------------------

echo ""
echo "--- Summary ---"
echo ""

SKILL_COUNT="${#INSTALLED_SKILLS[@]}"
if [ "$LINK" -eq 1 ]; then
  echo "Framework files: linked -- $CORE_COUNT core symlinks + $SKILL_COUNT skill(s) in $CLAUDE_DIR/ to $SCRIPT_DIR"
  echo "  A git pull or a branch switch in that clone changes the install. Keep the clone in place."
else
  echo "Framework files: copied ($CORE_COUNT core files + $SKILL_COUNT skill(s) to $CLAUDE_DIR/)"
fi

if [ "$SKILL_COUNT" -gt 0 ]; then
  echo ""
  echo "Skills installed (${SKILL_COUNT}):"
  for s in "${INSTALLED_SKILLS[@]}"; do
    echo "  $CLAUDE_DIR/skills/$s"
  done
fi

echo ""
echo "CLAUDE.md: $CLAUDE_MD_ACTION"
if [ -f "$CLAUDE_MD_BACKUP" ]; then
  echo "  Backup: $CLAUDE_MD_BACKUP (one-shot, preserved across reinstalls)"
fi

echo ""
echo "$SETTINGS_SUMMARY"
if [ -f "$SETTINGS_BACKUP" ]; then
  echo "  Backup: $SETTINGS_BACKUP (one-shot, preserved across reinstalls)"
fi

echo ""
echo "Wiki folder: $WIKI_ACTION"
python3 "$SKILL_REVIEW" config | grep '"wiki_dir"' | sed 's/^/ /'
echo "  Change it with: python3 $SKILL_REVIEW config --wiki-dir <path>"

OPTIONAL_MISSING+=$(python3 "$SETTINGS_TOOL" tools "$SETTINGS_JSON")
if [ -n "$OPTIONAL_MISSING" ]; then
  echo ""
  echo "Optional tools that are missing. The command after the colon installs each one:"
  printf '%s\n' "$OPTIONAL_MISSING"
fi

if agentic_is_windows && ! command python3 -c '' >/dev/null 2>&1; then
  echo ""
  echo "Windows note: the hooks find Python by themselves ($AGENTIC_PYTHON)."
  echo "  Skill steps tell Claude to run 'python3', which is not a real command here."
  echo "  To make it one in Git Bash, run:"
  echo "    mkdir -p ~/bin"
  # The backslashes are literal text for the user to copy, not escapes.
  # shellcheck disable=SC2028
  echo "    printf '#!/bin/sh\\nexec \"$AGENTIC_PYTHON\" \"\$@\"\\n' > ~/bin/python3"
fi

echo ""
echo "How to use:"
echo "  /agentic <task>         Front door for any non-trivial task. Tier is inferred;"
echo "                          use --tier=trivial|medium|full to override."
echo "  /init-agentic           Scaffold .localdev/workflow/ in the current project."
echo "  /handoff <name>         Write a cross-session handoff from current context."
echo "  /board                  Show the project's cards as a kanban page."
echo "  /skill-review           Weekly review: which skills to keep, merge, promote or retire."
echo ""
echo "  Handle scoped work directly; use planning and delegation when useful."
echo "  Continue through the requested outcome and focused verification."
echo ""

if [ "$ALL_PASS" -eq 0 ]; then
  echo "All checks passed. Installation complete."
else
  echo "One or more checks FAILED. Review output above."
  exit 1
fi
