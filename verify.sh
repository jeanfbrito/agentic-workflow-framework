#!/usr/bin/env bash
# verify.sh -- Standalone verification for Agentic Workflow Framework
# Checks that the framework is correctly installed in ~/.claude/
# (or in CLAUDE_CONFIG_DIR, when it is set).
# Prints [x] for pass, [ ] for fail. Exits 1 if any check fails.
# Can be run standalone after manual edits, or called by install.sh.

set -uo pipefail
shopt -s nullglob

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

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
# The hook fixtures below must not see the project of the session that runs
# this script: the ledger hooks use this variable to find a ledger.
unset CLAUDE_PROJECT_DIR
# Scratch files of the checks below.
VERIFY_TMP=$(mktemp -d)
trap 'rm -rf "$VERIFY_TMP"' EXIT

PASS=0
FAIL=1
ALL_PASS=1

check() {
  local desc="$1"
  local code="$2"
  if [ "$code" -eq 0 ]; then
    echo "[x] $desc"
  else
    echo "[ ] $desc"
    ALL_PASS=0
  fi
}

# ---------------------------------------------------------------------------
# Check 1 -- every repo framework file is installed in ~/.claude/
#            (list derived from repo contents, so new agents/commands are
#             covered automatically)
# ---------------------------------------------------------------------------

FILES=( "$CLAUDE_DIR/AGENTIC.md" )
for f in "$SCRIPT_DIR"/agents/*.md; do
  FILES+=( "$CLAUDE_DIR/agents/$(basename "$f")" )
done
for f in "$SCRIPT_DIR"/commands/*.md; do
  FILES+=( "$CLAUDE_DIR/commands/$(basename "$f")" )
done
for f in "$SCRIPT_DIR"/hooks/*.sh "$SCRIPT_DIR"/hooks/*.cjs "$SCRIPT_DIR/scripts/ledger-append.sh"; do
  FILES+=( "$CLAUDE_DIR/hooks/$(basename "$f")" )
done
ALL_FILES=0
for f in "${FILES[@]}"; do
  [ -f "$f" ] || { ALL_FILES=1; echo "    missing: $f" >&2; }
done
check "${#FILES[@]} framework files exist in $CLAUDE_DIR/" "$ALL_FILES"

# ---------------------------------------------------------------------------
# Check 2 -- an installed hook is executable when its repo file is
# ---------------------------------------------------------------------------

for f in "$SCRIPT_DIR"/hooks/*.sh "$SCRIPT_DIR/scripts/ledger-append.sh"; do
  [ -x "$f" ] || continue
  h="$(basename "$f")"
  if test -x "$CLAUDE_DIR/hooks/$h"; then
    check "$h is executable" "$PASS"
  else
    check "$h is executable" "$FAIL"
  fi
done

# ---------------------------------------------------------------------------
# Check 3 -- CLAUDE.md contains @AGENTIC.md import
# ---------------------------------------------------------------------------

if grep -qF '@AGENTIC.md' "$CLAUDE_DIR/CLAUDE.md" 2>/dev/null; then
  check "CLAUDE.md contains @AGENTIC.md" "$PASS"
else
  check "CLAUDE.md contains @AGENTIC.md" "$FAIL"
fi

# ---------------------------------------------------------------------------
# Check 4 -- settings.json is valid JSON and has every framework entry. The
#            hook entries and permission globs come from one list in
#            scripts/agentic-settings.py. A missing one is named on stderr.
# ---------------------------------------------------------------------------

if [ -s "$CLAUDE_DIR/settings.json" ] && python3 "$SETTINGS_TOOL" check "$CLAUDE_DIR/settings.json" 2>/dev/null; then
  check "settings.json is valid JSON" "$PASS"
else
  check "settings.json is valid JSON" "$FAIL"
fi

if python3 "$SETTINGS_TOOL" status "$CLAUDE_DIR/settings.json" "$(agentic_native_path "$CLAUDE_DIR")"; then
  check "settings.json has every framework hook entry and permission glob" "$PASS"
else
  check "settings.json has every framework hook entry and permission glob" "$FAIL"
fi

# ---------------------------------------------------------------------------
# Check 5 -- orchestrator hook short-prompt bypass + work-verb trigger
# ---------------------------------------------------------------------------

SHORT_OUT=$(echo '{"prompt":"hi"}' | bash "$CLAUDE_DIR/hooks/orchestrator.sh" 2>/dev/null)
if [ -z "$SHORT_OUT" ]; then
  check "orchestrator hook: short prompt produces no output" "$PASS"
else
  check "orchestrator hook: short prompt produces no output" "$FAIL"
fi

LONG_OUT=$(echo '{"prompt":"please refactor the auth middleware and add retry logic"}' | bash "$CLAUDE_DIR/hooks/orchestrator.sh" 2>/dev/null)
if echo "$LONG_OUT" | grep -q '^orchestrator:'; then
  check "orchestrator hook: work-verb prompt produces 'orchestrator:' output" "$PASS"
else
  check "orchestrator hook: work-verb prompt produces 'orchestrator:' output" "$FAIL"
fi

# Without jq the hook must take the prompt from the event JSON. The full JSON
# is not a fallback: it holds `cwd`, and a folder named "build" once made each
# prompt look like work. Here `command -v jq` reports "not found".
orchestrator_without_jq() {
  (
    # The hook calls this function: bash exports it to the child process.
    # shellcheck disable=SC2317,SC2329
    command() { [ "${2:-}" = jq ] && return 1; builtin command "$@"; }
    export -f command
    bash "$SCRIPT_DIR/hooks/orchestrator.sh" 2>/dev/null
  )
}
NOJQ_CHAT=$(printf '%s\n' '{"session_id":"s","cwd":"/home/me/build/app","prompt":"what do you think about this idea overall?"}' | orchestrator_without_jq)
NOJQ_WORK=$(printf '%s\n' '{"cwd":"/x","prompt":"ok \"then\"\nfix the retry logic in the client"}' | orchestrator_without_jq)
if [ -z "$NOJQ_CHAT" ] && echo "$NOJQ_WORK" | grep -q '^orchestrator:'; then
  check "orchestrator hook without jq: reads the prompt, not the paths in the event JSON" "$PASS"
else
  check "orchestrator hook without jq: reads the prompt, not the paths in the event JSON" "$FAIL"
fi

# ---------------------------------------------------------------------------
# Check 5b -- test-run advisor: fires on a foreground test or type-check run,
# skips background runs, subagents and other commands. The first case is the
# real command that ran three times in one session, once per cherry-pick batch.
# ---------------------------------------------------------------------------

TRA_STATE=$(mktemp -d)
tra() { AGENTIC_STATE_DIR="$TRA_STATE" bash "$SCRIPT_DIR/hooks/test-run-advisor.sh" 2>/dev/null; }
TRA_REAL=$(echo '{"session_id":"v1","tool_input":{"command":"cd apps/meteor && TZ=UTC npx jest client/lib/e2ee client/lib/e2eeSearch 2>&1 | grep Tests"}}' | tra)
TRA_AGAIN=$(echo '{"session_id":"v1","tool_input":{"command":"yarn test src/x"}}' | tra)
TRA_TSC=$(echo '{"session_id":"v2","tool_input":{"command":"npx tsc --noEmit --skipLibCheck"}}' | tra)
TRA_BG=$(echo '{"session_id":"v3","tool_input":{"command":"yarn test","run_in_background":true}}' | tra)
TRA_SUB=$(echo '{"session_id":"v4","agent_id":"a1","tool_input":{"command":"yarn test"}}' | tra)
TRA_OTHER=$(echo '{"session_id":"v5","tool_input":{"command":"ls jest.config.js"}}' | tra)
rm -rf "$TRA_STATE"
if ! command -v jq >/dev/null 2>&1; then
  # The hook is silent by design without jq. Report it, do not fail.
  echo "[-] test-run advisor: foreground jest and tsc runs get advice (SKIPPED: jq is not installed)"
elif echo "$TRA_REAL" | grep -q 'test-run:' && echo "$TRA_TSC" | grep -q 'test-run:'; then
  check "test-run advisor: foreground jest and tsc runs get advice" "$PASS"
else
  check "test-run advisor: foreground jest and tsc runs get advice" "$FAIL"
fi
if [ -z "$TRA_AGAIN$TRA_BG$TRA_SUB$TRA_OTHER" ]; then
  check "test-run advisor: rate limit, background, subagent and non-test commands stay silent" "$PASS"
else
  check "test-run advisor: rate limit, background, subagent and non-test commands stay silent" "$FAIL"
fi

# ---------------------------------------------------------------------------
# Check 5b2 -- push-run advisor: before a git push, it lists the queued or
# running CI runs of the branch. The first case is the real one: a test-only
# push cancelled a queued signed macOS build.
# ---------------------------------------------------------------------------

PRA_RUNS='[{"databaseId":44414726503,"workflowName":"Build pull request artifacts","status":"queued","headSha":"280a52a42aa"},{"databaseId":1,"workflowName":"Validate pull request","status":"completed","headSha":"280a52a42aa"}]'
pra() { PUSH_ADVISOR_RUNS_JSON="$1" bash "$SCRIPT_DIR/hooks/push-run-advisor.sh" 2>/dev/null; }
pra_input() { printf '{"cwd":"%s","tool_input":{"command":"%s"}}' "$SCRIPT_DIR" "$1"; }
PRA_REAL=$(pra_input 'git add x \u0026\u0026 git commit -qm y \u0026\u0026 git push -q' | pra "$PRA_RUNS")
PRA_DONE=$(pra_input 'git push' | pra '[{"databaseId":1,"workflowName":"W","status":"completed","headSha":"abc"}]')
PRA_SUB=$(printf '{"agent_id":"a1","cwd":"%s","tool_input":{"command":"git push"}}' "$SCRIPT_DIR" | pra "$PRA_RUNS")
PRA_OTHER=$(pra_input 'git status' | pra "$PRA_RUNS")
if echo "$PRA_REAL" | grep -q 'push-run:.*#44414726503 (queued' && ! echo "$PRA_REAL" | grep -q '#1 '; then
  check "push-run advisor: a push lists the queued build and not the finished run" "$PASS"
else
  check "push-run advisor: a push lists the queued build and not the finished run" "$FAIL"
fi
if [ -z "$PRA_DONE$PRA_SUB$PRA_OTHER" ]; then
  check "push-run advisor: no active run, subagent and non-push commands stay silent" "$PASS"
else
  check "push-run advisor: no active run, subagent and non-push commands stay silent" "$FAIL"
fi
# `git push origin feat` from another branch: the runs that matter are those of feat.
PRA_DIR=$(mktemp -d)
git -C "$PRA_DIR" init -q \
  && git -C "$PRA_DIR" -c user.name=verify -c user.email=verify@localhost commit -q --allow-empty -m init \
  && git -C "$PRA_DIR" branch feat
PRA_BRANCH=$(printf '{"cwd":"%s","tool_input":{"command":"git push origin feat"}}' "$(agentic_native_path "$PRA_DIR")" | pra "$PRA_RUNS")
if echo "$PRA_BRANCH" | grep -q 'push-run: branch feat has'; then
  check "push-run advisor: names the pushed branch when it is not the current one" "$PASS"
else
  check "push-run advisor: names the pushed branch when it is not the current one" "$FAIL"
fi
rm -rf "$PRA_DIR"

# ---------------------------------------------------------------------------
# Check 5b3 -- format-check advisor: before a commit or push, it names the
# changed files that the repo's formatter rejects. The first case is the real
# one: on Rocket.Chat PR #43785, oxlint passed and CI failed on
# `yarn format:check` (oxfmt). A stub formatter rejects bad.ts.
# ---------------------------------------------------------------------------

if command -v jq >/dev/null 2>&1; then
  FCA_DIR=$(mktemp -d)
  printf '{"scripts":{"format:check":"oxfmt --check"}}\n' >"$FCA_DIR/package.json"
  printf 'ok\n' >"$FCA_DIR/good.ts"
  printf 'ok\n' >"$FCA_DIR/bad.ts"
  git -C "$FCA_DIR" init -q && git -C "$FCA_DIR" add -A \
    && git -C "$FCA_DIR" -c user.name=verify -c user.email=verify@localhost commit -qm init
  printf 'changed\n' >"$FCA_DIR/good.ts"
  printf 'changed\n' >"$FCA_DIR/bad.ts"
  FCA_STUB="$FCA_DIR/../fca-stub-$$.sh"
  # The text is the stub script: its variables must stay as written.
  # shellcheck disable=SC2016
  printf '#!/usr/bin/env bash\nfor f in "$@"; do [ "$f" = bad.ts ] && { echo "$f (0ms)"; exit 1; }; done\nexit 0\n' >"$FCA_STUB"
  chmod +x "$FCA_STUB"
  fca() { FORMAT_ADVISOR_TOOL="${2:-$FCA_STUB}" bash "$SCRIPT_DIR/hooks/format-check-advisor.sh" <<<"$1" 2>/dev/null; }
  fca_payload() { printf '{"cwd":"%s","tool_input":{"command":"%s"}%s}' "$FCA_DIR" "$1" "${2:-}"; }
  FCA_REAL=$(fca "$(fca_payload 'git add -A && git commit -qm x && git push')")
  FCA_SUB=$(fca "$(fca_payload 'git push' ',"agent_id":"a1"')")
  FCA_OTHER=$(fca "$(fca_payload 'git status')")
  FCA_BROKEN=$(fca "$(fca_payload 'git push')" false)
  printf 'ok\n' >"$FCA_DIR/bad.ts"
  FCA_CLEAN=$(fca "$(fca_payload 'git commit -qm y')")
  printf '{"scripts":{"lint":"oxlint"}}\n' >"$FCA_DIR/package.json"
  printf 'changed\n' >"$FCA_DIR/bad.ts"
  FCA_NOSCRIPT=$(fca "$(fca_payload 'git push')")
  rm -rf "$FCA_DIR" "$FCA_STUB"
  if echo "$FCA_REAL" | grep -q 'format-check:.*bad\.ts' && ! echo "$FCA_REAL" | grep -q 'good\.ts'; then
    check "format-check advisor: a push names the file that the formatter rejects, and not the clean one" "$PASS"
  else
    check "format-check advisor: a push names the file that the formatter rejects, and not the clean one" "$FAIL"
  fi
  if [ -z "$FCA_SUB$FCA_OTHER$FCA_BROKEN$FCA_CLEAN$FCA_NOSCRIPT" ]; then
    check "format-check advisor: subagent, non-git, broken formatter, clean files and no format:check script stay silent" "$PASS"
  else
    check "format-check advisor: subagent, non-git, broken formatter, clean files and no format:check script stay silent" "$FAIL"
  fi
else
  # The hook is silent by design without jq. Report it, do not fail.
  echo "[-] format-check advisor (SKIPPED: jq is not installed)"
fi

# ---------------------------------------------------------------------------
# Check 5c -- GitNexus scope hook: in a linked worktree it fills a missing
# repo and, for detect_changes, a missing worktree. It keeps values that the
# call already has, and it stays silent in a repo without a .gitnexus index.
# ---------------------------------------------------------------------------

if command -v node >/dev/null 2>&1; then
  GNS_DIR=$(cd "$(mktemp -d)" && pwd -P)
  # The hook payload gives cwd as a native path. On Windows, node cannot read an MSYS /tmp path.
  GNS_CWD=$(agentic_native_path "$GNS_DIR")
  git -C "$GNS_DIR" init -q main && git -C "$GNS_DIR/main" -c user.name=verify -c user.email=verify@localhost commit -q --allow-empty -m init \
    && git -C "$GNS_DIR/main" worktree add -q "$GNS_DIR/wt" -b wt 2>/dev/null
  mkdir -p "$GNS_DIR/main/.gitnexus"
  gns() { node "$SCRIPT_DIR/hooks/gitnexus-scope.cjs" 2>/dev/null; }
  GNS_FILL=$(printf '{"tool_name":"mcp__gitnexus__detect_changes","cwd":"%s","tool_input":{}}' "$GNS_CWD/wt" | gns)
  GNS_KEEP=$(printf '{"tool_name":"mcp__gitnexus__detect_changes","cwd":"%s","tool_input":{"repo":"x","worktree":"/y"}}' "$GNS_CWD/wt" | gns)
  rm -rf "$GNS_DIR/main/.gitnexus"
  GNS_NOIDX=$(printf '{"tool_name":"mcp__gitnexus__impact","cwd":"%s","tool_input":{}}' "$GNS_CWD/main" | gns)
  rm -rf "$GNS_DIR"
  if echo "$GNS_FILL" | python3 -c "import json,sys; u=json.load(sys.stdin)['hookSpecificOutput']['updatedInput']; import os; sys.exit(0 if os.path.basename(u['repo']) == 'main' and os.path.basename(u['worktree']) == 'wt' else 1)" 2>/dev/null; then
    check "gitnexus-scope: fills repo and worktree in a linked worktree" "$PASS"
  else
    check "gitnexus-scope: fills repo and worktree in a linked worktree" "$FAIL"
  fi
  if [ -z "$GNS_KEEP$GNS_NOIDX" ]; then
    check "gitnexus-scope: keeps given values, silent without an index" "$PASS"
  else
    check "gitnexus-scope: keeps given values, silent without an index" "$FAIL"
  fi
fi

# ---------------------------------------------------------------------------
# Check 5d -- harness-leak scanner: unit tests with a fake ~/.claude and real
# temporary repos, and the hook wrapper reaches the scanner. `discover -s`
# works from each current folder; a test file path does not.
# ---------------------------------------------------------------------------

if python3 -m unittest discover -s "$SCRIPT_DIR/skills/harness-leak-review/tests" >/dev/null 2>&1; then
  check "harness-leak scanner: unit tests pass" "$PASS"
else
  check "harness-leak scanner: unit tests pass" "$FAIL"
fi
if python3 -m unittest discover -s "$SCRIPT_DIR/hooks/tests" >/dev/null 2>&1; then
  check "gitnexus-scope hook: unit tests pass" "$PASS"
else
  check "gitnexus-scope hook: unit tests pass" "$FAIL"
fi
# A shared repository (it has a remote) and an edit that names a personal agent.
HL_DIR=$(agentic_native_path "$(cd "$(mktemp -d)" && pwd -P)")
mkdir -p "$HL_DIR/home/.claude/agents" "$HL_DIR/repo"
echo x > "$HL_DIR/home/.claude/agents/watcher.md"
git -C "$HL_DIR/repo" init -q 2>/dev/null
git -C "$HL_DIR/repo" remote add origin https://github.com/team/app.git 2>/dev/null
echo 'Clean guidance.' > "$HL_DIR/repo/AGENTS.md"
# The backticks are text for the scanner, not a command.
# shellcheck disable=SC2016
HL_OUT=$(printf '{"tool_name":"Edit","tool_input":{"file_path":"%s","old_string":"x","new_string":"Dispatch `watcher`."}}' "$HL_DIR/repo/AGENTS.md" \
  | HARNESS_LEAKS_HOME="$HL_DIR/home" bash "$SCRIPT_DIR/hooks/harness-leak-advisor.sh" 2>/dev/null)
rm -rf "$HL_DIR"
if echo "$HL_OUT" | grep -q 'personal agent'; then
  check "harness-leak advisor hook: starts the scanner and gives its advice" "$PASS"
else
  check "harness-leak advisor hook: starts the scanner and gives its advice" "$FAIL"
fi

# ---------------------------------------------------------------------------
# Check 5e -- struggle advisor: advises at the third real Bash failure in a
# session. The cases are the failures of one real session: a yt-dlp rate
# limit retried by hand. Bare "Exit code 1" (a grep with no match), subagent
# failures and a fourth failure inside the rate limit stay silent.
# ---------------------------------------------------------------------------

SA_STATE=$(mktemp -d)
sa() { AGENTIC_STATE_DIR="$SA_STATE" bash "$SCRIPT_DIR/hooks/struggle-advisor.sh" 2>/dev/null; }
sa_fail() { jq -n --arg s "$1" --arg e "$2" '{session_id: $s, tool_name: "Bash", error: $e}'; }
SA_1=$(sa_fail s1 $'Exit code 1\nERROR: Unable to download video subtitles for \'en\': HTTP Error 429: Too Many Requests' | sa)
SA_GREP=$(sa_fail s1 'Exit code 1' | sa)
SA_2=$(sa_fail s1 $'Exit code 1\nERROR: could not find chrome cookies database' | sa)
SA_3=$(sa_fail s1 $'Exit code 1\nERROR: HTTP Error 429: Too Many Requests' | sa)
SA_4=$(sa_fail s1 $'Exit code 2\nusage: yt2txt' | sa)
SA_SUB=$( { sa_fail s2 $'Exit code 1\nx'; } | jq '. + {agent_id: "a1"}' | sa)
rm -rf "$SA_STATE"
if [ -z "$SA_1$SA_GREP$SA_2" ] && echo "$SA_3" | grep -q 'struggle:'; then
  check "struggle advisor: silent on failures 1-2 and bare exit codes, advises on the third real failure" "$PASS"
else
  check "struggle advisor: silent on failures 1-2 and bare exit codes, advises on the third real failure" "$FAIL"
fi
if [ -z "$SA_4$SA_SUB" ]; then
  check "struggle advisor: rate limit and subagent failures stay silent" "$PASS"
else
  check "struggle advisor: rate limit and subagent failures stay silent" "$FAIL"
fi

# ---------------------------------------------------------------------------
# Check 5f -- calm prompts: no NEVER/MUST/MANDATORY in capitals in the agent,
# command and skill prompts or AGENTIC.md. The old agent files had 10.
# ---------------------------------------------------------------------------

if EMPH_OUT=$(python3 "$SCRIPT_DIR/scripts/check-emphasis.py" "$SCRIPT_DIR" 2>&1); then
  check "calm prompts: no shouted rules in shipped prompts" "$PASS"
else
  echo "$EMPH_OUT" | head -5
  check "calm prompts: no shouted rules in shipped prompts" "$FAIL"
fi

# ---------------------------------------------------------------------------
# Check 6 -- session-scan.sh three-state test (exercises the real repo hook,
#            not a duplicated inline logic string)
# ---------------------------------------------------------------------------

# State A -- no .localdev/workflow dir
TMPDIR_A=$(mktemp -d)
STATE_A=$(cd "$TMPDIR_A" && echo '{"source":"startup"}' | bash "$SCRIPT_DIR/hooks/session-scan.sh" 2>/dev/null)
rm -rf "$TMPDIR_A"
if [ -z "$STATE_A" ]; then
  check "session-scan.sh state A (no .localdev/workflow): silent" "$PASS"
else
  check "session-scan.sh state A (no .localdev/workflow): silent" "$FAIL"
fi

# State B -- .localdev/workflow exists, nothing else -- digest is just "armed"
TMPDIR_B=$(mktemp -d)
mkdir -p "$TMPDIR_B/.localdev/workflow/handoffs"
STATE_B=$(cd "$TMPDIR_B" && echo '{"source":"startup"}' | bash "$SCRIPT_DIR/hooks/session-scan.sh" 2>/dev/null)
rm -rf "$TMPDIR_B"
if echo "$STATE_B" | grep -q 'agentic: armed'; then
  check "session-scan.sh state B (no blockers): prints 'armed'" "$PASS"
else
  check "session-scan.sh state B (no blockers): prints 'armed'" "$FAIL"
fi

# State C -- blockers.md has valid entry header
TMPDIR_C=$(mktemp -d)
mkdir -p "$TMPDIR_C/.localdev/workflow/handoffs"
echo '## 2026-04-16 14:00 -- test' > "$TMPDIR_C/.localdev/workflow/blockers.md"
STATE_C=$(cd "$TMPDIR_C" && echo '{"source":"startup"}' | bash "$SCRIPT_DIR/hooks/session-scan.sh" 2>/dev/null)
rm -rf "$TMPDIR_C"
if echo "$STATE_C" | grep -q 'Active blocker'; then
  check "session-scan.sh state C (active blocker): prints blocker warning" "$PASS"
else
  check "session-scan.sh state C (active blocker): prints blocker warning" "$FAIL"
fi

# State D -- the session's current folder is not the project root: Claude Code
# runs a hook in the current folder, and that folder follows a Bash `cd`.
TMPDIR_D=$(mktemp -d)
mkdir -p "$TMPDIR_D/.localdev/workflow/handoffs" "$TMPDIR_D/src/deep" "$TMPDIR_D/vendor/lib/.git"
STATE_D_SUB=$(cd "$TMPDIR_D/src/deep" && echo '{"source":"startup"}' | bash "$SCRIPT_DIR/hooks/session-scan.sh" 2>/dev/null)
# A nested repository with no ledger is another project.
STATE_D_NESTED=$(cd "$TMPDIR_D/vendor/lib" && echo '{"source":"startup"}' | bash "$SCRIPT_DIR/hooks/session-scan.sh" 2>/dev/null)
# A folder outside the project: the folder where the session started has the ledger.
STATE_D_OUTSIDE=$(cd / && echo '{"source":"startup"}' | CLAUDE_PROJECT_DIR="$TMPDIR_D" bash "$SCRIPT_DIR/hooks/session-scan.sh" 2>/dev/null)
rm -rf "$TMPDIR_D"
if echo "$STATE_D_SUB" | grep -q 'agentic: armed' && [ -z "$STATE_D_NESTED" ] \
   && echo "$STATE_D_OUTSIDE" | grep -q 'agentic: armed'; then
  check "session-scan.sh state D (after cd): finds the ledger from a subfolder and from outside the project" "$PASS"
else
  check "session-scan.sh state D (after cd): finds the ledger from a subfolder and from outside the project" "$FAIL"
fi

# ---------------------------------------------------------------------------
# Check 6b -- pre-compact.sh snapshot + session-scan.sh compaction-aware branch
# ---------------------------------------------------------------------------

TMPDIR_PC=$(mktemp -d)
mkdir -p "$TMPDIR_PC/.localdev/workflow"
cat > "$TMPDIR_PC/.localdev/workflow/todo.md" <<'EOF'
# Todo

## [doing] In-flight card
- Assignee: builder-fast
- Attempts: 1/2
- DoD: something
- Deps: none
EOF

(cd "$TMPDIR_PC" && echo '{"trigger":"auto"}' | bash "$SCRIPT_DIR/hooks/pre-compact.sh" >/dev/null 2>&1)
if [ -f "$TMPDIR_PC/.localdev/workflow/_precompact-snapshot.md" ]; then
  check "pre-compact.sh creates snapshot for an open [doing] card" "$PASS"
else
  check "pre-compact.sh creates snapshot for an open [doing] card" "$FAIL"
fi

COMPACT_OUT=$(cd "$TMPDIR_PC" && echo '{"source":"compact"}' | bash "$SCRIPT_DIR/hooks/session-scan.sh" 2>/dev/null)
if echo "$COMPACT_OUT" | grep -q 'compacted/resumed mid-session' && echo "$COMPACT_OUT" | python3 -m json.tool >/dev/null 2>&1; then
  check "session-scan.sh injects compaction warning first + valid JSON" "$PASS"
else
  check "session-scan.sh injects compaction warning first + valid JSON" "$FAIL"
fi
if [ -f "$TMPDIR_PC/.localdev/workflow/_precompact-snapshot.md" ]; then
  check "session-scan.sh removes snapshot after compact-source injection" "$FAIL"
else
  check "session-scan.sh removes snapshot after compact-source injection" "$PASS"
fi

(cd "$TMPDIR_PC" && echo '{"trigger":"auto"}' | bash "$SCRIPT_DIR/hooks/pre-compact.sh" >/dev/null 2>&1)
STARTUP_OUT=$(cd "$TMPDIR_PC" && echo '{"source":"startup"}' | bash "$SCRIPT_DIR/hooks/session-scan.sh" 2>/dev/null)
if echo "$STARTUP_OUT" | grep -q 'compacted/resumed mid-session'; then
  check "session-scan.sh does NOT inject compaction warning on startup" "$FAIL"
else
  check "session-scan.sh does NOT inject compaction warning on startup" "$PASS"
fi
if [ -f "$TMPDIR_PC/.localdev/workflow/_precompact-snapshot.md" ]; then
  check "session-scan.sh deletes stale snapshot on startup" "$FAIL"
else
  check "session-scan.sh deletes stale snapshot on startup" "$PASS"
fi

rm -rf "$TMPDIR_PC"

# ---------------------------------------------------------------------------
# Check 6c -- stop-ledger-audit.sh fixture (positive + negative + malformed)
# ---------------------------------------------------------------------------

TMPDIR_SA=$(mktemp -d)
mkdir -p "$TMPDIR_SA/.localdev/workflow"
mkdir -p "$TMPDIR_SA/repo/src"

# Positive fixture: [doing] card never touched, blockers/board mismatch,
# 3 non-ledger files written, done.md stale (predates the transcript).
cat > "$TMPDIR_SA/.localdev/workflow/todo.md" <<'EOF'
# Todo

## [doing] Some active card
- Assignee: builder-fast
- Attempts: 1/2
- DoD: something
- Deps: none
EOF
cat > "$TMPDIR_SA/.localdev/workflow/blockers.md" <<'EOF'
# Active Blockers

## 2026-08-01 10:00 -- some blocker summary
- Context: test
EOF
echo "# Done" > "$TMPDIR_SA/.localdev/workflow/done.md"
touch -t 202001010000 "$TMPDIR_SA/.localdev/workflow/done.md"

TRANSCRIPT="$TMPDIR_SA/transcript.jsonl"
cat > "$TRANSCRIPT" <<EOF
{"type":"user","timestamp":"2026-08-09T03:00:00.000Z","message":{"role":"user","content":"start"}}
{"type":"assistant","timestamp":"2026-08-09T03:01:00.000Z","message":{"role":"assistant","content":[{"type":"tool_use","name":"Write","input":{"file_path":"$TMPDIR_SA/repo/src/a.js","content":"a"}}]}}
{"type":"assistant","timestamp":"2026-08-09T03:02:00.000Z","message":{"role":"assistant","content":[{"type":"tool_use","name":"Edit","input":{"file_path":"$TMPDIR_SA/repo/src/b.js","old_string":"x","new_string":"y"}}]}}
{"type":"assistant","timestamp":"2026-08-09T03:03:00.000Z","message":{"role":"assistant","content":[{"type":"tool_use","name":"Write","input":{"file_path":"$TMPDIR_SA/repo/src/c.js","content":"c"}}]}}
EOF

STOP_JSON=$(python3 -c "import json,sys; print(json.dumps({'transcript_path': sys.argv[1], 'stop_hook_active': False}))" "$TRANSCRIPT")
STOP_OUT=$(cd "$TMPDIR_SA" && echo "$STOP_JSON" | bash "$SCRIPT_DIR/hooks/stop-ledger-audit.sh" 2>/dev/null)

AUDIT_FILE="$TMPDIR_SA/.localdev/workflow/_audit-pending.md"
if [ -f "$AUDIT_FILE" ] \
   && grep -q 'files changed but done.md' "$AUDIT_FILE" \
   && grep -q 'left \[doing\]' "$AUDIT_FILE" \
   && grep -q 'blockers.md has entries' "$AUDIT_FILE"; then
  check "stop-ledger-audit.sh positive fixture: all 3 checks fire in _audit-pending.md" "$PASS"
else
  check "stop-ledger-audit.sh positive fixture: all 3 checks fire in _audit-pending.md" "$FAIL"
fi

if [ -n "$STOP_OUT" ] && echo "$STOP_OUT" | python3 -m json.tool >/dev/null 2>&1; then
  check "stop-ledger-audit.sh positive fixture: stdout is valid JSON" "$PASS"
else
  check "stop-ledger-audit.sh positive fixture: stdout is valid JSON" "$FAIL"
fi

# The same session stops again: it has the warnings already, so the same turn
# gets nothing, and the pending file stays for the next session.
STOP_OUT2=$(cd "$TMPDIR_SA" && echo "$STOP_JSON" | bash "$SCRIPT_DIR/hooks/stop-ledger-audit.sh" 2>/dev/null)
# A second session, with its current folder in a subfolder (after a Bash `cd`).
mkdir -p "$TMPDIR_SA/repo/src"
STOP_JSON_B=$(python3 -c "import json,sys; print(json.dumps({'session_id': 'b', 'transcript_path': sys.argv[1]}))" "$TRANSCRIPT")
STOP_OUT3=$(cd "$TMPDIR_SA/repo/src" && echo "$STOP_JSON_B" | bash "$SCRIPT_DIR/hooks/stop-ledger-audit.sh" 2>/dev/null)
if [ -z "$STOP_OUT2" ] && [ -f "$AUDIT_FILE" ] && echo "$STOP_OUT3" | grep -q 'left \[doing\]'; then
  check "stop-ledger-audit.sh: each warning one time per session, and the ledger is found from a subfolder" "$PASS"
else
  check "stop-ledger-audit.sh: each warning one time per session, and the ledger is found from a subfolder" "$FAIL"
fi

# A read-only session (no file written) gets no [doing] warning.
TMPDIR_RO=$(mktemp -d)
mkdir -p "$TMPDIR_RO/.localdev/workflow"
printf '# Todo\n\n## [doing] Some active card\n' > "$TMPDIR_RO/.localdev/workflow/todo.md"
RO_TRANSCRIPT="$TMPDIR_RO/transcript-ro.jsonl"
echo '{"type":"user","timestamp":"2026-08-09T03:00:00.000Z","message":{"role":"user","content":"read only"}}' > "$RO_TRANSCRIPT"
RO_JSON=$(python3 -c "import json,sys; print(json.dumps({'session_id': 'ro', 'transcript_path': sys.argv[1]}))" "$RO_TRANSCRIPT")
RO_OUT=$(cd "$TMPDIR_RO" && echo "$RO_JSON" | bash "$SCRIPT_DIR/hooks/stop-ledger-audit.sh" 2>/dev/null)
if echo "$RO_OUT" | grep -q 'left \[doing\]'; then
  check "stop-ledger-audit.sh: a session that wrote no files gets no [doing] warning" "$FAIL"
else
  check "stop-ledger-audit.sh: a session that wrote no files gets no [doing] warning" "$PASS"
fi
rm -rf "$TMPDIR_RO"

# Negative fixture: fresh done.md, no [doing] cards, consistent (empty) blockers.
# The audit file of the positive fixture is still there: the session that wrote
# it must remove it, or the next session gets warnings that are fixed.
cat > "$TMPDIR_SA/.localdev/workflow/todo.md" <<'EOF'
# Todo
EOF
: > "$TMPDIR_SA/.localdev/workflow/blockers.md"
echo "# Done" > "$TMPDIR_SA/.localdev/workflow/done.md"
# Force a fixed future mtime (not "now") so this check isn't time-of-day
# flaky relative to the transcript's fixed 2026-08-09T03:00 timestamp.
touch -t 209912310000 "$TMPDIR_SA/.localdev/workflow/done.md"

NEG_OUT=$(cd "$TMPDIR_SA" && echo "$STOP_JSON_B" | bash "$SCRIPT_DIR/hooks/stop-ledger-audit.sh" 2>/dev/null)
NEG_EXIT=$?
if [ ! -f "$AUDIT_FILE" ] && [ -z "$NEG_OUT" ] && [ "$NEG_EXIT" -eq 0 ]; then
  check "stop-ledger-audit.sh negative fixture: stale audit file removed, no output, exit 0" "$PASS"
else
  check "stop-ledger-audit.sh negative fixture: stale audit file removed, no output, exit 0" "$FAIL"
fi

# Malformed stdin / missing transcript_path / garbage transcript -- exit 0 silently.
MALFORMED_OUT=$(cd "$TMPDIR_SA" && echo 'not json' | bash "$SCRIPT_DIR/hooks/stop-ledger-audit.sh" 2>/dev/null)
MALFORMED_EXIT=$?
NOTRANSCRIPT_OUT=$(cd "$TMPDIR_SA" && echo '{}' | bash "$SCRIPT_DIR/hooks/stop-ledger-audit.sh" 2>/dev/null)
NOTRANSCRIPT_EXIT=$?
GARBAGE="$TMPDIR_SA/garbage.jsonl"
printf 'not json\nalso not json\n{"partial":' > "$GARBAGE"
GARBAGE_JSON=$(python3 -c "import json,sys; print(json.dumps({'transcript_path': sys.argv[1]}))" "$GARBAGE")
GARBAGE_OUT=$(cd "$TMPDIR_SA" && echo "$GARBAGE_JSON" | bash "$SCRIPT_DIR/hooks/stop-ledger-audit.sh" 2>/dev/null)
GARBAGE_EXIT=$?
if [ "$MALFORMED_EXIT" -eq 0 ] && [ -z "$MALFORMED_OUT" ] \
   && [ "$NOTRANSCRIPT_EXIT" -eq 0 ] && [ -z "$NOTRANSCRIPT_OUT" ] \
   && [ "$GARBAGE_EXIT" -eq 0 ] && [ -z "$GARBAGE_OUT" ]; then
  check "stop-ledger-audit.sh: malformed stdin / missing transcript_path / garbage transcript all exit 0 silently" "$PASS"
else
  check "stop-ledger-audit.sh: malformed stdin / missing transcript_path / garbage transcript all exit 0 silently" "$FAIL"
fi

rm -rf "$TMPDIR_SA"

# ---------------------------------------------------------------------------
# Check 6d -- ledger-append.sh concurrency + error-path fixture
# ---------------------------------------------------------------------------

TMPDIR_LA=$(mktemp -d)
mkdir -p "$TMPDIR_LA/.localdev/workflow"
(
  cd "$TMPDIR_LA" || exit 1
  LA_TARGET="done"
  for i in $(seq 20); do
    printf '## entry %s\nline2-%s\nline3-%s\n' "$i" "$i" "$i" \
      | bash "$SCRIPT_DIR/scripts/ledger-append.sh" "$LA_TARGET" &
  done
  wait
)

LA_CHECK=$(python3 - "$TMPDIR_LA/.localdev/workflow/done.md" <<'PYEOF'
import re
import sys

path = sys.argv[1]
try:
    with open(path) as fh:
        text = fh.read()
except Exception:
    print("FAIL: could not read done.md")
    sys.exit(0)

headers = re.findall(r"^## entry (\d+)$", text, re.MULTILINE)
if len(headers) != 20:
    print(f"FAIL: expected 20 '## entry' headers, found {len(headers)}")
    sys.exit(0)
if sorted(int(h) for h in headers) != list(range(1, 21)):
    print("FAIL: entry numbers are not exactly 1..20")
    sys.exit(0)

lines = text.split("\n")
ok = True
for idx, line in enumerate(lines):
    m = re.match(r"^## entry (\d+)$", line)
    if not m:
        continue
    n = m.group(1)
    expected = [f"## entry {n}", f"line2-{n}", f"line3-{n}"]
    actual = lines[idx:idx + 3]
    if actual != expected:
        ok = False
        print(f"FAIL: entry {n} lines not contiguous/in-order: {actual!r} != {expected!r}")
        break
if ok:
    print("PASS: all 20 entries contiguous, in order, un-interleaved")
PYEOF
)

if echo "$LA_CHECK" | grep -q '^PASS'; then
  check "ledger-append.sh concurrency: 20 parallel appends, all intact and un-interleaved" "$PASS"
else
  # Print the reason: this check failed on CI with no message to read.
  printf '    %s\n' "$LA_CHECK" "    timed-out writers: $(grep -c 'lock-timeout' "$TMPDIR_LA/.localdev/workflow/done.md" 2>/dev/null)" >&2
  check "ledger-append.sh concurrency: 20 parallel appends, all intact and un-interleaved" "$FAIL"
fi

if [ -e "$TMPDIR_LA/.localdev/workflow/.done.md.lock" ]; then
  check "ledger-append.sh concurrency: lock removed after run" "$FAIL"
else
  check "ledger-append.sh concurrency: lock removed after run" "$PASS"
fi

# A lock dir left by a crashed writer (2020 mtime) must be swept at once on
# both GNU and BSD stat. On Linux, `stat -f` is filesystem status and once
# broke the age arithmetic, so the writer died and the entry was lost.
TMPDIR_STALE=$(mktemp -d)
mkdir -p "$TMPDIR_STALE/.localdev/workflow/.done.md.lock"
touch -t 202001010000 "$TMPDIR_STALE/.localdev/workflow/.done.md.lock"
(cd "$TMPDIR_STALE" && printf '## stale-entry\n' | bash "$SCRIPT_DIR/scripts/ledger-append.sh" "done" 2>/dev/null)
if grep -q '^## stale-entry$' "$TMPDIR_STALE/.localdev/workflow/done.md" 2>/dev/null \
   && ! grep -q 'lock-timeout' "$TMPDIR_STALE/.localdev/workflow/done.md" \
   && [ ! -e "$TMPDIR_STALE/.localdev/workflow/.done.md.lock" ]; then
  check "ledger-append.sh: stale lock swept at once, entry appended without timeout" "$PASS"
else
  check "ledger-append.sh: stale lock swept at once, entry appended without timeout" "$FAIL"
fi
rm -rf "$TMPDIR_STALE"

(cd "$TMPDIR_LA" && echo hi | bash "$SCRIPT_DIR/scripts/ledger-append.sh" bogus >/dev/null 2>"$VERIFY_TMP/ledger_err.txt")
LA_BOGUS_EXIT=$?
if [ "$LA_BOGUS_EXIT" -ne 0 ] && [ -s "$VERIFY_TMP/ledger_err.txt" ]; then
  check "ledger-append.sh: unknown target exits nonzero with stderr" "$PASS"
else
  check "ledger-append.sh: unknown target exits nonzero with stderr" "$FAIL"
fi
rm -f "$VERIFY_TMP/ledger_err.txt"

TMPDIR_LA_NOWF=$(mktemp -d)
(cd "$TMPDIR_LA_NOWF" && LA_TARGET="done" && echo hi | bash "$SCRIPT_DIR/scripts/ledger-append.sh" "$LA_TARGET" >/dev/null 2>"$VERIFY_TMP/ledger_err2.txt")
LA_NOWF_EXIT=$?
if [ "$LA_NOWF_EXIT" -ne 0 ] && [ -s "$VERIFY_TMP/ledger_err2.txt" ]; then
  check "ledger-append.sh: missing .localdev/workflow/ exits nonzero with stderr" "$PASS"
else
  check "ledger-append.sh: missing .localdev/workflow/ exits nonzero with stderr" "$FAIL"
fi
rm -f "$VERIFY_TMP/ledger_err2.txt"
rm -rf "$TMPDIR_LA_NOWF"

rm -rf "$TMPDIR_LA"

# ---------------------------------------------------------------------------
# Check 6e -- blocker defaults + standing orders in session-scan.sh
# ---------------------------------------------------------------------------

TMPDIR_SS=$(mktemp -d)
mkdir -p "$TMPDIR_SS/.localdev/workflow"
cat > "$TMPDIR_SS/.localdev/workflow/blockers.md" <<'EOF'
# Active Blockers

## 2026-10-05 10:00 -- pick the cache backend
- Context: test
- What I need: redis or sqlite
- Default if no answer: use sqlite behind the CacheStore interface
- Files involved: src/cache.ts
EOF
cat > "$TMPDIR_SS/.localdev/workflow/standing.md" <<'EOF'
1. Never push without asking.
2. Run the focused spec, not the full suite.
EOF
cat > "$TMPDIR_SS/.localdev/workflow/todo.md" <<'EOF'
# Todo

## [blocked] Cache backend
- Attempts: 0/2
EOF
(cd "$TMPDIR_SS" && echo '{"trigger":"auto"}' | bash "$SCRIPT_DIR/hooks/pre-compact.sh" >/dev/null 2>&1)
SS_OUT=$(cd "$TMPDIR_SS" && echo '{"source":"compact"}' | bash "$SCRIPT_DIR/hooks/session-scan.sh" 2>/dev/null)
SS_CHECK=$(printf '%s' "$SS_OUT" | python3 -c '
import json, sys
ctx = json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"]
lines = ctx.split("\n")
want = "1. Never push without asking.\n2. Run the focused spec, not the full suite."
bi = next(i for i, l in enumerate(lines) if "Active blocker: 2026-10-05 10:00" in l)
ok_default = lines[bi + 1] == "   Default if no answer: use sqlite behind the CacheStore interface"
ok_standing = want in ctx
ok_order = 0 <= ctx.find("compacted/resumed") < ctx.find(want) < ctx.find("Active blocker")
print("PASS" if ok_default else "FAIL-default", "PASS" if ok_standing and ok_order else "FAIL-standing")
' 2>/dev/null)
if [ "${SS_CHECK%% *}" = "PASS" ]; then
  check "session-scan.sh prints each blocker's 'Default if no answer' under its title" "$PASS"
else
  check "session-scan.sh prints each blocker's 'Default if no answer' under its title" "$FAIL"
fi
if [ "${SS_CHECK##* }" = "PASS" ]; then
  check "session-scan.sh injects standing.md verbatim, after the compaction notice (source=compact)" "$PASS"
else
  check "session-scan.sh injects standing.md verbatim, after the compaction notice (source=compact)" "$FAIL"
fi
# Orders longer than the digest: the digest names the file, so they are not lost.
for ((i = 0; i < 300; i++)); do echo "$i. keep rule number $i"; done > "$TMPDIR_SS/.localdev/workflow/standing.md"
if (cd "$TMPDIR_SS" && echo '{"source":"startup"}' | bash "$SCRIPT_DIR/hooks/session-scan.sh" 2>/dev/null) \
    | grep -q 'Read .localdev/workflow/standing.md before you start'; then
  check "session-scan.sh points to standing.md when the orders do not fit the digest" "$PASS"
else
  check "session-scan.sh points to standing.md when the orders do not fit the digest" "$FAIL"
fi
rm -rf "$TMPDIR_SS"

# ---------------------------------------------------------------------------
# Check 6f -- stop-ledger-audit.sh Verified-sha and decision-log checks
# ---------------------------------------------------------------------------

TMPDIR_VS=$(mktemp -d)
mkdir -p "$TMPDIR_VS/.localdev/workflow"
(cd "$TMPDIR_VS" && git init -q && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init) >/dev/null 2>&1
VS_HEAD=$(cd "$TMPDIR_VS" && git rev-parse --short HEAD 2>/dev/null)
cat > "$TMPDIR_VS/.localdev/workflow/todo.md" <<'EOF'
# Todo

## [todo] Stale card
- Tier: full
- Verified: test @ 0000000
EOF
echo "# Done" > "$TMPDIR_VS/.localdev/workflow/done.md"
VS_TRANSCRIPT="$TMPDIR_VS/transcript.jsonl"
echo '{"type":"user","timestamp":"2026-08-09T03:00:00.000Z","message":{"role":"user","content":"start"}}' > "$VS_TRANSCRIPT"
VS_JSON=$(python3 -c "import json,sys; print(json.dumps({'transcript_path': sys.argv[1], 'session_id': 's1'}))" "$VS_TRANSCRIPT")
VS_OUT1=$(cd "$TMPDIR_VS" && echo "$VS_JSON" | bash "$SCRIPT_DIR/hooks/stop-ledger-audit.sh" 2>/dev/null)
VS_OUT2=$(cd "$TMPDIR_VS" && echo "$VS_JSON" | bash "$SCRIPT_DIR/hooks/stop-ledger-audit.sh" 2>/dev/null)
if [ -n "$VS_HEAD" ] && echo "$VS_OUT1" | grep -q "verified at 0000000, HEAD is $VS_HEAD" \
   && echo "$VS_OUT1" | grep -q 'has no decisions.tsv row this session' \
   && echo "$VS_OUT1" | python3 -m json.tool >/dev/null 2>&1; then
  check "stop-ledger-audit.sh: stale Verified sha and missing full-tier decision row both warn" "$PASS"
else
  check "stop-ledger-audit.sh: stale Verified sha and missing full-tier decision row both warn" "$FAIL"
fi
if [ -z "$VS_OUT2" ]; then
  check "stop-ledger-audit.sh: same session, same warnings -> rate-limited (silent)" "$PASS"
else
  check "stop-ledger-audit.sh: same session, same warnings -> rate-limited (silent)" "$FAIL"
fi
VS_AGENT=$(python3 -c "import json,sys; print(json.dumps({'transcript_path': sys.argv[1], 'session_id': 's2', 'agent_id': 'a1'}))" "$VS_TRANSCRIPT")
VS_OUT3=$(cd "$TMPDIR_VS" && echo "$VS_AGENT" | bash "$SCRIPT_DIR/hooks/stop-ledger-audit.sh" 2>/dev/null)
if [ -z "$VS_OUT3" ]; then
  check "stop-ledger-audit.sh: subagent payload (agent_id) is skipped" "$PASS"
else
  check "stop-ledger-audit.sh: subagent payload (agent_id) is skipped" "$FAIL"
fi
sed -i.bak "s/@ 0000000/@ $VS_HEAD/" "$TMPDIR_VS/.localdev/workflow/todo.md"
(cd "$TMPDIR_VS" && bash "$SCRIPT_DIR/scripts/ledger-append.sh" decision build "chose X" "faster" "abc123" "tests green")
VS_JSON3=$(python3 -c "import json,sys; print(json.dumps({'transcript_path': sys.argv[1], 'session_id': 's3'}))" "$VS_TRANSCRIPT")
VS_OUT4=$(cd "$TMPDIR_VS" && echo "$VS_JSON3" | bash "$SCRIPT_DIR/hooks/stop-ledger-audit.sh" 2>/dev/null)
if [ -z "$VS_OUT4" ]; then
  check "stop-ledger-audit.sh: Verified @ HEAD + decision row this session -> silent" "$PASS"
else
  check "stop-ledger-audit.sh: Verified @ HEAD + decision row this session -> silent" "$FAIL"
fi
rm -rf "$TMPDIR_VS"

# ---------------------------------------------------------------------------
# Check 6g -- ledger-append.sh decision target (header, sanitize, usage)
# ---------------------------------------------------------------------------

TMPDIR_DL=$(mktemp -d)
mkdir -p "$TMPDIR_DL/.localdev/workflow"
(
  cd "$TMPDIR_DL" || exit 1
  bash "$SCRIPT_DIR/scripts/ledger-append.sh" decision frame "split	the
card" "=cmd()" "-1" "@here" >/dev/null 2>&1
  bash "$SCRIPT_DIR/scripts/ledger-append.sh" decision build "kept default" "reversible" "+abc" "open" >/dev/null 2>&1
)
DL_CHECK=$(python3 - "$TMPDIR_DL/.localdev/workflow/decisions.tsv" <<'PYEOF'
import re, sys
rows = open(sys.argv[1]).read().split("\n")
ok = (
    rows[0] == "ts\tphase\tdecision\twhy\tevidence\tresult"
    and len(rows) == 4 and rows[3] == ""
    and all(len(r.split("\t")) == 6 for r in rows[1:3])
    and re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", rows[1].split("\t")[0])
    and rows[1].split("\t")[1:] == ["frame", "split the card", "'=cmd()", "'-1", "'@here"]
    and rows[2].split("\t")[4] == "'+abc"
)
print("PASS" if ok else "FAIL")
PYEOF
)
if [ "$DL_CHECK" = "PASS" ]; then
  check "ledger-append.sh decision: header once, 6 cells, tabs/newlines stripped, = + - @ escaped" "$PASS"
else
  check "ledger-append.sh decision: header once, 6 cells, tabs/newlines stripped, = + - @ escaped" "$FAIL"
fi
(cd "$TMPDIR_DL" && bash "$SCRIPT_DIR/scripts/ledger-append.sh" decision too few >/dev/null 2>"$TMPDIR_DL/err.txt")
DL_USAGE_EXIT=$?
if [ "$DL_USAGE_EXIT" -ne 0 ] && [ -s "$TMPDIR_DL/err.txt" ]; then
  check "ledger-append.sh decision: wrong arg count exits nonzero with usage on stderr" "$PASS"
else
  check "ledger-append.sh decision: wrong arg count exits nonzero with usage on stderr" "$FAIL"
fi
rm -rf "$TMPDIR_DL"

# ---------------------------------------------------------------------------
# Check 7 -- repo structural integrity (ported from Codex validate.mjs)
# Validates the source repo at $SCRIPT_DIR, not the ~/.claude/ install.
# ---------------------------------------------------------------------------

# 7a -- .claude-plugin/plugin.json exists and is valid JSON
PLUGIN_JSON="$SCRIPT_DIR/.claude-plugin/plugin.json"
if [ -f "$PLUGIN_JSON" ] && python3 -c "import json,sys; json.load(open(sys.argv[1]))" "$PLUGIN_JSON" 2>/dev/null; then
  check ".claude-plugin/plugin.json exists and is valid JSON" "$PASS"
else
  check ".claude-plugin/plugin.json exists and is valid JSON" "$FAIL"
fi

# 7b -- agent files exist in agents/ (count derived from repo contents, not
#       hardcoded, so new agents don't require an installer/verify edit)
AGENT_FILES=("$SCRIPT_DIR"/agents/*.md)
if [ "${#AGENT_FILES[@]}" -gt 0 ]; then
  check "all ${#AGENT_FILES[@]} agent files exist in agents/" "$PASS"
else
  check "agent files exist in agents/" "$FAIL"
fi

# 7c -- command files exist in commands/ (count derived from repo contents)
COMMAND_FILES=("$SCRIPT_DIR"/commands/*.md)
if [ "${#COMMAND_FILES[@]}" -gt 0 ]; then
  check "all ${#COMMAND_FILES[@]} command files exist in commands/" "$PASS"
else
  check "command files exist in commands/" "$FAIL"
fi

# 7d -- every repo skill has a SKILL.md with valid frontmatter (--- ... description:)
for skill_dir in "$SCRIPT_DIR/skills"/*/; do
  [ -d "$skill_dir" ] || continue
  s="$(basename "$skill_dir")"
  SKILL_FILE="$skill_dir/SKILL.md"
  if [ -f "$SKILL_FILE" ] \
     && head -n 1 "$SKILL_FILE" | grep -qx -- '---' \
     && grep -q '^description:' "$SKILL_FILE"; then
    check "skill exists with frontmatter: skills/$s/SKILL.md" "$PASS"
  else
    check "skill exists with frontmatter: skills/$s/SKILL.md" "$FAIL"
  fi
done

# 7d-guard -- a vacuous loop must not read as success. If skills/*/ matched
#             nothing, the loop above emitted zero checks and the suite would
#             pass having verified nothing.
SKILL_N=0
for skill_dir in "$SCRIPT_DIR/skills"/*/; do
  [ -d "$skill_dir" ] && SKILL_N=$((SKILL_N + 1))
done
if [ "$SKILL_N" -gt 0 ]; then
  check "repo contains at least one skill ($SKILL_N found)" "$PASS"
else
  check "repo contains at least one skill" "$FAIL"
fi

# 7e -- every repo hook script passes the bash syntax check
for f in "$SCRIPT_DIR"/hooks/*.sh; do
  h="$(basename "$f")"
  if bash -n "$f" 2>/dev/null; then
    check "hooks/$h parses" "$PASS"
  else
    check "hooks/$h parses" "$FAIL"
  fi
done

# 7f -- the plugin and the shell installer run the same hooks: plugin.json
#       names every hook in scripts/agentic-settings.py, and each file exists.
if python3 "$SETTINGS_TOOL" plugin "$SCRIPT_DIR"; then
  check "plugin.json runs every hook that settings.json runs, and each hook file exists" "$PASS"
else
  check "plugin.json runs every hook that settings.json runs, and each hook file exists" "$FAIL"
fi

# 7g -- plugin install: AGENTIC.md reaches the session in parts. Claude Code
#       replaces a hook output over 10,000 characters with a short preview, and
#       the file is longer. plugin.json starts the hook one time per part.
INJECT_N=$(grep -c 'inject-agentic-context.sh' "$SCRIPT_DIR/.claude-plugin/plugin.json")
INJECT_OK=0
: > "$VERIFY_TMP/agentic-parts"
for n in $(seq "$INJECT_N"); do
  HOME="$VERIFY_TMP/no-home" CLAUDE_CONFIG_DIR='' bash "$SCRIPT_DIR/hooks/inject-agentic-context.sh" "$n" \
    > "$VERIFY_TMP/agentic-part" 2>/dev/null
  [ "$(wc -c < "$VERIFY_TMP/agentic-part")" -le 10000 ] || INJECT_OK=1
  cat "$VERIFY_TMP/agentic-part" >> "$VERIFY_TMP/agentic-parts"
done
cmp -s "$VERIFY_TMP/agentic-parts" "$SCRIPT_DIR/AGENTIC.md" || INJECT_OK=1
check "plugin: the $INJECT_N AGENTIC.md parts join to the full file, each under 10,000 characters" "$INJECT_OK"

# 7g2 -- plugin install alone: each command in plugin.json runs as written,
#        with CLAUDE_PLUGIN_ROOT, in a config folder that has no shell install.
#        The checks above call the hook files directly. A wrong path or a
#        wrong argument in plugin.json shows only when the command itself runs.
PL_HOME=$(agentic_native_path "$(cd "$(mktemp -d)" && pwd -P)")
mkdir -p "$PL_HOME/proj" "$PL_HOME/.claude" "$PL_HOME/state"
PL_OK=0
PL_N=0
: > "$VERIFY_TMP/plugin-start"
while IFS="$(printf '\t')" read -r PL_EVENT PL_CMD; do
  PL_N=$((PL_N + 1))
  PL_OUT="$VERIFY_TMP/plugin-out"
  [ "$PL_EVENT" = "SessionStart" ] && PL_OUT="$VERIFY_TMP/plugin-start-one"
  if printf '{"session_id":"verify-plugin","hook_event_name":"%s","source":"startup","cwd":"%s","prompt":"hello","tool_name":"Bash","tool_input":{"command":"ls"}}' \
       "$PL_EVENT" "$PL_HOME/proj" \
     | (cd "$PL_HOME/proj" && HOME="$PL_HOME" CLAUDE_CONFIG_DIR="$PL_HOME/.claude" CLAUDE_PROJECT_DIR="$PL_HOME/proj" \
          AGENTIC_STATE_DIR="$PL_HOME/state" CLAUDE_PLUGIN_ROOT="$(agentic_native_path "$SCRIPT_DIR")" \
          bash -c "$PL_CMD" > "$PL_OUT" 2> "$VERIFY_TMP/plugin-err"); then
    [ "$PL_EVENT" = "SessionStart" ] && cat "$PL_OUT" >> "$VERIFY_TMP/plugin-start"
  else
    PL_OK=1
    printf '    plugin command failed (%s): %s\n' "$PL_EVENT" "$PL_CMD" >&2
    head -3 "$VERIFY_TMP/plugin-err" >&2
  fi
done <<PLEOF
$(python3 -c '
import json, sys
for event, entries in json.load(open(sys.argv[1], encoding="utf-8")).get("hooks", {}).items():
    for item in entries:
        for hook in item.get("hooks", []):
            print(event + "\t" + hook["command"])
' "$SCRIPT_DIR/.claude-plugin/plugin.json")
PLEOF
grep -q '^# Agentic Workflow Framework' "$VERIFY_TMP/plugin-start" || PL_OK=1
[ "$PL_N" -gt 0 ] || PL_OK=1
check "plugin alone: the $PL_N commands of plugin.json run with no shell install, and AGENTIC.md reaches the session" "$PL_OK"
rm -rf "$PL_HOME" 2>/dev/null

# 7h -- plugin install: the allow hook approves a write only on the working
#       paths of the project. A link out of the ledger folder and the ledger
#       of another project get no decision, so the permission prompt shows.
AW_DIR=$(agentic_native_path "$(cd "$(mktemp -d)" && pwd -P)")
mkdir -p "$AW_DIR/proj/.localdev/workflow" "$AW_DIR/proj/docs" "$AW_DIR/outside"
AW_CWD="$AW_DIR/proj"
allow_hook() {
  printf '{"cwd":"%s","tool_input":{"file_path":"%s"}}' "$AW_CWD" "$1" \
    | bash "$SCRIPT_DIR/hooks/allow-workflow-paths.sh" 2>/dev/null
}
AW_OK=0
allow_hook "$AW_DIR/proj/.localdev/workflow/todo.md" | grep -q '"allow"' || AW_OK=1
allow_hook ".localdev/workflow/handoffs/x.md" | grep -q '"allow"' || AW_OK=1
allow_hook "docs/KNOWN_ISSUES.md" | grep -q '"allow"' || AW_OK=1
check "allow hook: approves the ledger files and docs/KNOWN_ISSUES.md of the project" "$AW_OK"
AW_OK=0
[ -z "$(allow_hook "$AW_DIR/proj/.localdev/workflow/../../../outside/x")" ] || AW_OK=1
[ -z "$(allow_hook "$AW_DIR/outside/.localdev/workflow/x.sh")" ] || AW_OK=1
[ -z "$(allow_hook "$AW_DIR/proj/src/app.py")" ] || AW_OK=1
# Windows without Developer Mode makes a copy, not a link: no link, no case.
ln -s "$AW_DIR/outside" "$AW_DIR/proj/.localdev/workflow/notes" 2>/dev/null
if [ -L "$AW_DIR/proj/.localdev/workflow/notes" ]; then
  [ -z "$(allow_hook "$AW_DIR/proj/.localdev/workflow/notes/authorized_keys")" ] || AW_OK=1
fi
# A repository can ship .localdev or KNOWN_ISSUES.md as a link: git stores links.
AW_CWD="$AW_DIR/proj2"
mkdir -p "$AW_CWD/docs"
ln -s "$AW_DIR/outside" "$AW_CWD/.localdev" 2>/dev/null
ln -s "$AW_DIR/outside/rc" "$AW_CWD/docs/KNOWN_ISSUES.md" 2>/dev/null
if [ -L "$AW_CWD/.localdev" ]; then
  [ -z "$(allow_hook ".localdev/workflow/x.md")" ] || AW_OK=1
  [ -z "$(allow_hook "docs/KNOWN_ISSUES.md")" ] || AW_OK=1
fi
check "allow hook: no decision for a link out of the project, another project, or a source file" "$AW_OK"
rm -rf "$AW_DIR"

if [ -f "$SCRIPT_DIR/scripts/ledger-append.sh" ] && bash -n "$SCRIPT_DIR/scripts/ledger-append.sh" 2>/dev/null; then
  check "scripts/ledger-append.sh exists in repo and parses" "$PASS"
else
  check "scripts/ledger-append.sh exists in repo and parses" "$FAIL"
fi

# ---------------------------------------------------------------------------
# Check 8 -- every repo skill is installed in ~/.claude/skills/
#            (list derived from repo contents)
# ---------------------------------------------------------------------------

for skill_dir in "$SCRIPT_DIR/skills"/*/; do
  [ -d "$skill_dir" ] || continue
  s="$(basename "$skill_dir")"
  if test -f "$CLAUDE_DIR/skills/$s/SKILL.md"; then
    check "$CLAUDE_DIR/skills/$s/SKILL.md exists" "$PASS"
  else
    check "$CLAUDE_DIR/skills/$s/SKILL.md exists" "$FAIL"
  fi
done

# ---------------------------------------------------------------------------
# Check 8b -- every relative doc link in the INSTALLED AGENTIC.md resolves to a
#             real file under ~/.claude/. The doctrine loads its detail on
#             demand, so a link that dangles at runtime silently removes that
#             guidance with nothing else catching it. Parsed from the file, so
#             it tracks whatever the doctrine currently links to. Zero links is
#             a failure, not a pass -- that is the vacuous case.
# ---------------------------------------------------------------------------

if python3 - "$CLAUDE_DIR/AGENTIC.md" <<'PYEOF'
import os, re, sys
path = os.path.expanduser(sys.argv[1])
if not os.path.isfile(path):
    sys.exit(1)
base = os.path.dirname(path)
links = re.findall(r"\]\(([^)]+\.md)\)", open(path).read())
rel = [l for l in links if not l.startswith(("http://", "https://"))]
missing = [l for l in rel if not os.path.isfile(os.path.join(base, l))]
if missing:
    print("dangling: " + ", ".join(missing), file=sys.stderr)
sys.exit(1 if (missing or not rel) else 0)
PYEOF
then
  check "installed AGENTIC.md: every relative doc link resolves under $CLAUDE_DIR/" "$PASS"
else
  check "installed AGENTIC.md: every relative doc link resolves under $CLAUDE_DIR/" "$FAIL"
fi

# ---------------------------------------------------------------------------
# Check 9 -- settings.json permissions.allow does NOT contain a Write(path)
#            rule or a stale .claude/mytasks glob (Check 4 covers the globs
#            that must be there)
# ---------------------------------------------------------------------------

# Claude Code matches file permissions only against Edit(path) rules and
# warns at startup about every Write(path) rule, so none may remain.
if python3 - "$CLAUDE_DIR/settings.json" <<'PYEOF'
import json, sys, os
path = sys.argv[1]
if not os.path.isfile(path):
    sys.exit(0)
data = json.load(open(path))
allow = data.get("permissions", {}).get("allow", [])
dead = [g for g in allow if g.startswith("Write(") and g != "Write"]
if dead:
    print("dead Write(path) rules (use Edit(path)): " + ", ".join(dead), file=sys.stderr)
sys.exit(1 if dead else 0)
PYEOF
then
  check "settings.json permissions.allow contains NO Write(path) rules" "$PASS"
else
  check "settings.json permissions.allow contains NO Write(path) rules" "$FAIL"
fi

if python3 - "$CLAUDE_DIR/settings.json" <<'PYEOF'
import json, sys, os
path = sys.argv[1]
if not os.path.isfile(path):
    sys.exit(0)
data = json.load(open(path))
allow = data.get("permissions", {}).get("allow", [])
stale = [g for g in allow if '.claude/mytasks' in g]
sys.exit(1 if stale else 0)
PYEOF
then
  check "settings.json permissions.allow contains NO stale .claude/mytasks globs" "$PASS"
else
  check "settings.json permissions.allow contains NO stale .claude/mytasks globs" "$FAIL"
fi

# ---------------------------------------------------------------------------
# Check 10 -- role/agent parity between agents/*.md and the delegation
#             reference's role table, in both directions. The doctrine no
#             longer pins model aliases (each role carries its own frontmatter
#             `model:`), so there is nothing to cross-check there; what can
#             still drift is a role documented with no definition, or a
#             definition absent from the table. Parsed fresh at runtime.
# ---------------------------------------------------------------------------

ROLE_REF="$SCRIPT_DIR/skills/agentic-workflow/references/delegation.md"

if [ ! -f "$ROLE_REF" ]; then
  check "delegation reference present (role table source)" "$FAIL"
else
  AGENT_N=0
  for agent_src in "$SCRIPT_DIR"/agents/*.md; do
    AGENT_N=$((AGENT_N + 1))
    agent_name="$(basename "$agent_src" .md)"
    if grep -qE "^\| *${agent_name} *\|" "$ROLE_REF"; then
      check "role documented in delegation reference: $agent_name" "$PASS"
    else
      check "role documented in delegation reference: $agent_name" "$FAIL"
    fi
  done

  if [ "$AGENT_N" -gt 0 ]; then
    check "repo contains at least one agent definition ($AGENT_N found)" "$PASS"
  else
    check "repo contains at least one agent definition" "$FAIL"
  fi

  ROLE_ROWS="$(mktemp)"
  grep -oE '^\| *[a-z][a-z-]* *\|' "$ROLE_REF" | tr -d '| ' > "$ROLE_ROWS"
  while IFS= read -r role; do
    [ -n "$role" ] || continue
    if [ -f "$SCRIPT_DIR/agents/$role.md" ]; then
      check "role table row has an agent definition: $role" "$PASS"
    else
      check "role table row has an agent definition: $role" "$FAIL"
    fi
  done < "$ROLE_ROWS"
  rm -f "$ROLE_ROWS"
fi

# ---------------------------------------------------------------------------
# Check 11 -- skill-review script on a synthetic Claude home: counts a real
#            Skill call, ignores a name that is only mentioned, flags a
#            session that saved a lesson with no wiki page, flags a session
#            that searched old transcripts with no transcript skill (missed
#            skill), and runs the nudge states (no wiki set, report ready,
#            reviewed).
# ---------------------------------------------------------------------------

SR="$SCRIPT_DIR/skills/skill-review/scripts/skill_review.py"
SR_HOME=$(mktemp -d)
mkdir -p "$SR_HOME/projects/p" "$SR_HOME/skills/used-skill" "$SR_HOME/skills/idle-skill" "$SR_HOME/wiki"
printf -- '---\nname: used-skill\ndescription: x\n---\n' > "$SR_HOME/skills/used-skill/SKILL.md"
printf -- '---\nname: idle-skill\ndescription: x\n---\n' > "$SR_HOME/skills/idle-skill/SKILL.md"
SR_TS=$(python3 -c "from datetime import datetime,timezone;print(datetime.now(timezone.utc).isoformat())")
cat > "$SR_HOME/projects/p/s1.jsonl" <<JSONL
{"type":"user","timestamp":"$SR_TS","cwd":"/tmp","message":{"role":"user","content":"mention idle-skill only"}}
{"type":"assistant","timestamp":"$SR_TS","message":{"role":"assistant","content":[{"type":"tool_use","name":"Skill","input":{"skill":"used-skill"}},{"type":"tool_use","name":"Write","input":{"file_path":"$SR_HOME/projects/p/memory/new-finding.md"}}]}}
JSONL
cat > "$SR_HOME/projects/p/s2.jsonl" <<JSONL
{"type":"user","timestamp":"$SR_TS","cwd":"/tmp","message":{"role":"user","content":"clean the disk again"}}
{"type":"assistant","timestamp":"$SR_TS","message":{"role":"assistant","content":[{"type":"tool_use","name":"Bash","input":{"command":"grep -l 'clean the disk' ~/.claude/projects/*/*.jsonl"}}]}}
JSONL
cat > "$SR_HOME/projects/p/s3.jsonl" <<JSONL
{"type":"user","timestamp":"$SR_TS","cwd":"/tmp","message":{"role":"user","content":"mine the sessions"}}
{"type":"assistant","timestamp":"$SR_TS","message":{"role":"assistant","content":[{"type":"tool_use","name":"Skill","input":{"skill":"session-mining"}},{"type":"tool_use","name":"Bash","input":{"command":"grep -l x ~/.claude/projects/*/*.jsonl"}}]}}
JSONL

SR_NUDGE_A=$(CLAUDE_CONFIG_DIR="$SR_HOME" python3 "$SR" nudge 2>/dev/null)
if echo "$SR_NUDGE_A" | grep -q 'no wiki folder is set'; then
  check "skill-review nudge: asks for a wiki folder when none is set" "$PASS"
else
  check "skill-review nudge: asks for a wiki folder when none is set" "$FAIL"
fi

CLAUDE_CONFIG_DIR="$SR_HOME" python3 "$SR" config --wiki-dir "$SR_HOME/wiki" >/dev/null 2>&1
CLAUDE_CONFIG_DIR="$SR_HOME" python3 "$SR" measure >/dev/null 2>&1
SR_RESULT=$(python3 - "$SR_HOME" <<'PYEOF'
import glob, json, sys
r = json.load(open(sorted(glob.glob(sys.argv[1] + "/agentic-state/skill-review/report-*.json"))[-1]))
uses = {s["key"]: s["uses_long"] for s in r["skills"]}
ok = (uses.get("used-skill") == 1 and uses.get("idle-skill") == 0
      and r["wiki"]["missed_count"] == 1 and r["missed_skill_count"] == 1)
print("ok" if ok else f"bad {uses} missed={r['wiki']['missed_count']} missed_skills={r['missed_skill_count']}")
PYEOF
)
if [ "$SR_RESULT" = "ok" ] && ls "$SR_HOME/wiki/Skill Reviews/"*"Skill Review.md" >/dev/null 2>&1; then
  check "skill-review measure: counts invoked only, flags missed wiki and missed skill, writes wiki report" "$PASS"
else
  check "skill-review measure: counts invoked only, flags missed wiki and missed skill, writes wiki report ($SR_RESULT)" "$FAIL"
fi

SR_NUDGE_B=$(CLAUDE_CONFIG_DIR="$SR_HOME" python3 "$SR" nudge 2>/dev/null)
CLAUDE_CONFIG_DIR="$SR_HOME" python3 "$SR" reviewed >/dev/null 2>&1
rm -f "$SR_HOME/agentic-state/skill-review/nudged-review"
SR_NUDGE_C=$(CLAUDE_CONFIG_DIR="$SR_HOME" python3 "$SR" nudge 2>/dev/null)
if echo "$SR_NUDGE_B" | grep -q 'report is ready' && [ -z "$SR_NUDGE_C" ]; then
  check "skill-review nudge: points to a new report, silent after review" "$PASS"
else
  check "skill-review nudge: points to a new report, silent after review" "$FAIL"
fi
rm -rf "$SR_HOME"

# ---------------------------------------------------------------------------
# Check -- role-spend prices Haiku 5.5 on its two rate cards. Two turns:
#   50K-token prompt at $0.10/MTok = $0.005, 150K-token prompt at $0.50/MTok
#   = $0.075. Total $0.08. One card for both turns would print $0.02.
# ---------------------------------------------------------------------------

RS_HOME=$(mktemp -d)
RS_DIR="$RS_HOME/projects/p/s/subagents"
mkdir -p "$RS_DIR"
echo '{"agentType":"finder"}' > "$RS_DIR/agent-x.meta.json"
python3 - "$RS_DIR/agent-x.jsonl" <<'PYEOF'
import json, sys
with open(sys.argv[1], 'w') as f:
    for i, n in enumerate((50_000, 150_000)):
        f.write(json.dumps({'type': 'assistant', 'message': {'id': f'm{i}', 'model': 'claude-haiku-5-5',
                            'usage': {'input_tokens': n, 'output_tokens': 0}}}) + '\n')
PYEOF
RS_OUT=$(CLAUDE_CONFIG_DIR="$RS_HOME" python3 "$SCRIPT_DIR/scripts/role-spend.py" --days 1 2>&1)
if echo "$RS_OUT" | grep -qF "est. \$0.08 " && echo "$RS_OUT" | grep -q '^finder '; then
  check "role-spend: prices Haiku 5.5 on both rate cards" "$PASS"
else
  check "role-spend: prices Haiku 5.5 on both rate cards (got: $(echo "$RS_OUT" | head -1))" "$FAIL"
fi
rm -rf "$RS_HOME"

# ---------------------------------------------------------------------------
# Check -- role-spend counts the main session and lists the top runs. A main
#   session turn with 100K Opus output tokens costs $2.00, a reviewer turn with
#   50K costs $1.00. Total $3.00. A report of subagents only would print $1.00.
# ---------------------------------------------------------------------------

RS_HOME=$(mktemp -d)
mkdir -p "$RS_HOME/projects/p/s/subagents"
echo '{"agentType":"reviewer","description":"probe review"}' > "$RS_HOME/projects/p/s/subagents/agent-y.meta.json"
python3 - "$RS_HOME/projects/p" <<'PYEOF'
import json, os, sys
for path, n in ((os.path.join(sys.argv[1], 's.jsonl'), 100_000),
                (os.path.join(sys.argv[1], 's/subagents/agent-y.jsonl'), 50_000)):
    with open(path, 'w') as f:
        f.write(json.dumps({'type': 'assistant', 'message': {'id': 'm', 'model': 'claude-opus-5-5',
                            'usage': {'input_tokens': 0, 'output_tokens': n}}}) + '\n')
PYEOF
RS_OUT=$(CLAUDE_CONFIG_DIR="$RS_HOME" python3 "$SCRIPT_DIR/scripts/role-spend.py" --days 1 --top 2 2>&1)
if echo "$RS_OUT" | grep -qF "est. \$3.00 " && echo "$RS_OUT" | grep -q '^(main session) ' \
   && echo "$RS_OUT" | grep -qE '^ +1\.00  reviewer .*probe review$'; then
  check "role-spend: counts the main session and lists the top runs" "$PASS"
else
  check "role-spend: counts the main session and lists the top runs (got: $(echo "$RS_OUT" | head -1))" "$FAIL"
fi
rm -rf "$RS_HOME"

# ---------------------------------------------------------------------------
# Check -- agentic-python.sh on Windows: when `python3` is the Microsoft Store
#   alias (prints an error, exits 9009), the resolver finds `python`, saves
#   its path, and a second run reads the saved path. The test fakes Windows
#   with OSTYPE=msys, so it runs on every platform. Also: on macOS and Linux
#   the resolver defines nothing.
# ---------------------------------------------------------------------------

AP_DIR=$(mktemp -d)
AP_REAL=$(python3 -c 'import sys; print(sys.executable.replace("\\", "/"))' | tr -d '\r')
mkdir -p "$AP_DIR/bin" "$AP_DIR/claude"
printf '#!/bin/sh\necho "Python was not found" >&2\nexit 9009\n' > "$AP_DIR/bin/python3"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$AP_REAL" > "$AP_DIR/bin/python"
chmod +x "$AP_DIR/bin/python3" "$AP_DIR/bin/python"
# The subshell is intended: it fakes Windows without changing this shell.
# shellcheck disable=SC2030,SC2031
ap_run() {
  (
    unset -f python3
    unset AGENTIC_PYTHON
    OSTYPE=msys
    PATH="$AP_DIR/bin:$PATH"
    CLAUDE_CONFIG_DIR="$AP_DIR/claude"
    # shellcheck source=hooks/agentic-python.sh
    . "$SCRIPT_DIR/hooks/agentic-python.sh"
    python3 -c 'import sys; print(sys.version_info[0], sys.flags.utf8_mode)'
  ) 2>/dev/null | tr -d '\r'
}
AP_FIRST=$(ap_run)
AP_CACHED=$(cat "$AP_DIR/claude/.agentic-python" 2>/dev/null)
AP_SECOND=$(ap_run)
AP_POSIX=$(
  unset -f python3
  OSTYPE=linux-gnu
  # shellcheck source=hooks/agentic-python.sh
  . "$SCRIPT_DIR/hooks/agentic-python.sh"
  if declare -F python3 >/dev/null; then echo defined; else echo none; fi
)
rm -rf "$AP_DIR"
if [ "$AP_FIRST" = "3 1" ] && [ "$AP_SECOND" = "3 1" ] && [ -n "$AP_CACHED" ] \
   && [ "$AP_POSIX" = "none" ]; then
  check "agentic-python.sh: skips a broken python3 on Windows, saves the path, no change on POSIX" "$PASS"
else
  check "agentic-python.sh: skips a broken python3 on Windows, saves the path, no change on POSIX (first=$AP_FIRST cached=$AP_CACHED second=$AP_SECOND posix=$AP_POSIX)" "$FAIL"
fi

# ---------------------------------------------------------------------------
# Check -- role-ab check accepts a valid spec and rejects a bad base commit
#   before any arm spends money.
# ---------------------------------------------------------------------------

RA_DIR=$(mktemp -d)
touch "$RA_DIR/brief.md" "$RA_DIR/grade.py"
ra_spec() {
  printf '{"out":"%s/out","agent":"builder-fast","arms":[{"id":"a","model":"haiku","effort":"low"}],"tasks":[{"id":"t","repo":"%s","base":"%s","brief":"brief.md","grade":"grade.py"}]}' \
    "$(agentic_native_path "$RA_DIR")" "$(agentic_native_path "$SCRIPT_DIR")" "$1"
}
ra_spec HEAD > "$RA_DIR/good.json"
ra_spec 0000000deadbeef > "$RA_DIR/bad.json"
RA_GOOD=$(python3 "$SCRIPT_DIR/scripts/role-ab.py" check "$RA_DIR/good.json" 2>&1); RA_GOOD_RC=$?
RA_BAD=$(python3 "$SCRIPT_DIR/scripts/role-ab.py" check "$RA_DIR/bad.json" 2>&1); RA_BAD_RC=$?
if [ "$RA_GOOD_RC" -eq 0 ] && [ "$RA_BAD_RC" -ne 0 ] && echo "$RA_BAD" | grep -q 'is not a commit'; then
  check "role-ab check: accepts a valid spec, rejects a bad base commit" "$PASS"
else
  check "role-ab check: accepts a valid spec, rejects a bad base commit (good=$RA_GOOD_RC: $RA_GOOD; bad=$RA_BAD_RC)" "$FAIL"
fi
rm -rf "$RA_DIR"

# ---------------------------------------------------------------------------
# Check -- the commit-msg hook rejects the message that shipped with hard STE
#   findings in 05137ae and accepts the clean message of f017cc5. Without a
#   linter it warns and allows the commit. CI has no linter, so CI runs only
#   that last part.
# ---------------------------------------------------------------------------

CM_HOOK="$SCRIPT_DIR/.githooks/commit-msg"
CM_DIR=$(mktemp -d)
cat > "$CM_DIR/bad" <<'MSGEOF'
fix: clear the shellcheck findings in the role-spend and role-ab checks

CI failed on shellcheck for three findings in the new verify.sh checks:
SC2016 for a dollar sign in single quotes, SC2059 for a variable printf
format, and SC2034 for an unused variable. The checks now use a fixed-string
grep, a literal printf format in a helper, and print the role-ab output when
they fail.
MSGEOF
cat > "$CM_DIR/good" <<'MSGEOF'
feat: add role-spend and role-ab to measure model tiers

`scripts/role-spend.py` reads the local subagent transcripts. It reports the
model that each role ran on, the token use, and the estimated cost per role.
MSGEOF
STE_LINT=/nonexistent bash "$CM_HOOK" "$CM_DIR/bad" >/dev/null 2>&1; CM_NOLINT=$?
if [ "$CM_NOLINT" -eq 0 ]; then
  check "commit-msg hook: without a linter, warns and allows the commit" "$PASS"
else
  check "commit-msg hook: without a linter, warns and allows the commit (exit $CM_NOLINT)" "$FAIL"
fi
CM_LINT="${STE_LINT:-$HOME/.claude/skills/asd-ste100/scripts/ste-lint.py}"
if [ -f "$CM_LINT" ]; then
  CM_BAD_OUT=$(bash "$CM_HOOK" "$CM_DIR/bad" 2>&1); CM_BAD=$?
  bash "$CM_HOOK" "$CM_DIR/good" >/dev/null 2>&1; CM_GOOD=$?
  if [ "$CM_BAD" -ne 0 ] && [ "$CM_GOOD" -eq 0 ] && echo "$CM_BAD_OUT" | grep -q 'long-sentence'; then
    check "commit-msg hook: rejects the 05137ae message, accepts a clean one" "$PASS"
  else
    check "commit-msg hook: rejects the 05137ae message, accepts a clean one (bad=$CM_BAD good=$CM_GOOD)" "$FAIL"
  fi
else
  echo "[-] commit-msg hook: STE check skipped, no linter at $CM_LINT"
fi
rm -rf "$CM_DIR"

# ---------------------------------------------------------------------------
# pre-commit hook: shellcheck on the staged scripts
#   The hook stops a commit when a staged script has a shellcheck finding,
#   and passes a clean script. Without shellcheck it warns and
#   allows the commit. A machine without shellcheck runs only that last part.
# ---------------------------------------------------------------------------

PC_HOOK="$SCRIPT_DIR/.githooks/pre-commit"
PC_DIR=$(mktemp -d)
git -C "$PC_DIR" init -q 2>/dev/null
cat > "$PC_DIR/bad.sh" <<'PCEOF'
#!/usr/bin/env bash
echo $1
PCEOF
cat > "$PC_DIR/good.sh" <<'PCEOF'
#!/usr/bin/env bash
echo "$1"
PCEOF
git -C "$PC_DIR" add good.sh
(cd "$PC_DIR" && SHELLCHECK=/nonexistent bash "$PC_HOOK" >/dev/null 2>&1); PC_NOSC=$?
if [ "$PC_NOSC" -eq 0 ]; then
  check "pre-commit hook: without shellcheck, warns and allows the commit" "$PASS"
else
  check "pre-commit hook: without shellcheck, warns and allows the commit (exit $PC_NOSC)" "$FAIL"
fi
if command -v "${SHELLCHECK:-shellcheck}" >/dev/null 2>&1; then
  (cd "$PC_DIR" && bash "$PC_HOOK" >/dev/null 2>&1); PC_GOOD=$?
  git -C "$PC_DIR" add bad.sh
  PC_BAD_OUT=$(cd "$PC_DIR" && bash "$PC_HOOK" 2>&1); PC_BAD=$?
  if [ "$PC_GOOD" -eq 0 ] && [ "$PC_BAD" -ne 0 ] && echo "$PC_BAD_OUT" | grep -q 'SC2086'; then
    check "pre-commit hook: stops a staged script with a finding, passes a clean one" "$PASS"
  else
    check "pre-commit hook: stops a staged script with a finding, passes a clean one (good=$PC_GOOD bad=$PC_BAD)" "$FAIL"
  fi
else
  echo "[-] pre-commit hook: shellcheck check skipped, shellcheck is not installed"
fi
rm -rf "$PC_DIR"

# ---------------------------------------------------------------------------
# pre-push hook: a note when plugin files changed after the version was set
#   The hook says nothing directly after a version change, gives a note when
#   a plugin file changed after it, and always lets the push continue.
# ---------------------------------------------------------------------------

PP_HOOK="$SCRIPT_DIR/.githooks/pre-push"
PP_DIR=$(mktemp -d)
pp_commit() { git -C "$PP_DIR" add -A && git -C "$PP_DIR" -c user.name=verify -c user.email=verify@localhost commit -q -m "$1"; }
mkdir -p "$PP_DIR/.claude-plugin" "$PP_DIR/hooks/tests"
git -C "$PP_DIR" init -q 2>/dev/null
printf '{\n  "version": "1.0.0"\n}\n' > "$PP_DIR/.claude-plugin/plugin.json"
pp_commit "version 1.0.0"
echo "test" > "$PP_DIR/hooks/tests/test_x.py"; echo "doc" > "$PP_DIR/README.md"
pp_commit "a test and a doc"
PP_QUIET=$(cd "$PP_DIR" && bash "$PP_HOOK" 2>&1); PP_RC1=$?
echo "echo hi" > "$PP_DIR/hooks/x.sh"
pp_commit "a hook"
PP_NOTE=$(cd "$PP_DIR" && bash "$PP_HOOK" 2>&1); PP_RC2=$?
printf '{\n  "version": "1.1.0"\n}\n' > "$PP_DIR/.claude-plugin/plugin.json"
pp_commit "version 1.1.0"
PP_AFTER=$(cd "$PP_DIR" && bash "$PP_HOOK" 2>&1)
if [ -z "$PP_QUIET" ] && [ -z "$PP_AFTER" ] && [ "$PP_RC1" -eq 0 ] && [ "$PP_RC2" -eq 0 ] \
   && echo "$PP_NOTE" | grep -q '1 plugin file(s) changed after the version was set to 1.0.0'; then
  check "pre-push hook: a note when a plugin file changed after the version, and the push continues" "$PASS"
else
  printf '    quiet=[%s] note=[%s] after=[%s] rc=%s,%s\n' "$PP_QUIET" "$PP_NOTE" "$PP_AFTER" "$PP_RC1" "$PP_RC2" >&2
  check "pre-push hook: a note when a plugin file changed after the version, and the push continues" "$FAIL"
fi
rm -rf "$PP_DIR"

# ---------------------------------------------------------------------------
# Result
# ---------------------------------------------------------------------------

echo ""
if [ "$ALL_PASS" -eq 1 ]; then
  echo "All checks passed."
  exit 0
else
  echo "One or more checks failed."
  exit 1
fi
