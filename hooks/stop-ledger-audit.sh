#!/usr/bin/env bash
# Windows: make `python3` start a real Python 3 (see agentic-python.sh).
# There, python3 is a function. The heredoc call below passes no arguments.
# shellcheck disable=SC2119
case "${BASH_SOURCE[0]}" in */* | *\\*) _agentic_lib="${BASH_SOURCE[0]%[/\\]*}/agentic-python.sh" ;; *) _agentic_lib=./agentic-python.sh ;; esac
# shellcheck source=hooks/agentic-python.sh
[ -f "$_agentic_lib" ] && . "$_agentic_lib"

# stop-ledger-audit.sh -- Stop hook: deterministic ledger hygiene checks.
#
# Diffs what the session actually touched (via the transcript JSONL) against
# .localdev/workflow/ ledger mtimes/content, and surfaces "ACTION REQUIRED"
# when discipline (card close-out, blocker consistency)
# looks like it slipped. Turns doctrine into a check instead of a hope.
#
# Checks (pure stat/grep/parse, all against CWD's .localdev/workflow/):
#   1. todo.md has an open [doing] card AND todo.md itself was never
#      written/edited this session AND the session wrote at least one file
#   2. blockers.md has entries with no matching [blocked] card in todo.md,
#      or vice versa
#   3. an open card's `- Verified: <kind> @ <sha>` names a sha that is not
#      `git rev-parse --short HEAD` (rate-limited)
#   4. an open card marked `- Tier: full` and no decisions.tsv row stamped
#      at/after the session's first transcript timestamp (rate-limited)
#   5. >=3 project files were written this session, or a builder subagent
#      got a task, no card is [doing], AND no card moved (todo.md and done.md are older than the first
#      transcript timestamp, or absent)
#
# Rate limit: each distinct warning goes to the same turn once per session
# (payload session_id, else transcript_path). State lives in
# .localdev/workflow/.audit-nag-state.json, one list per session, so two
# sessions in one repository do not reset each other.
#
# Delivery: overwrites (never appends) .localdev/workflow/_audit-pending.md
# with every problem that is true now -- session-scan.sh (SessionStart) injects
# it into the next digest and deletes it. When nothing is wrong any more, the
# session that wrote the file removes it, so the next session does not get a
# warning that is already fixed. The warnings that are new for this session
# also go to the same turn via hookSpecificOutput.additionalContext (confirmed
# honored for Stop). Never uses decision:"block" -- hygiene warnings should
# not force continuation.
#
# Must be fast (<1s) and NEVER block the stop: always exits 0. Skips
# entirely when .localdev/workflow/ is absent, transcript_path is
# missing/unreadable, stop_hook_active is true (avoid loops), agent_id is
# present (subagent call), or the
# transcript is fully unparseable (schema drift/garbage -- no signal, no
# warning). Transcript JSONL schema is UNDOCUMENTED; parsed defensively,
# bad lines skipped individually.

set -uo pipefail

# Capture the hook's real stdin BEFORE handing off to python3 -- see
# session-scan.sh's header comment for why (heredoc-as-script-source would
# otherwise starve sys.stdin.read() of the piped JSON).
HOOK_STDIN_JSON="$(cat)"
export HOOK_STDIN_JSON

# The current folder follows a Bash `cd`. Move to the folder that has the ledger.
declare -F agentic_cd_workflow_root >/dev/null && agentic_cd_workflow_root

python3 <<'PYEOF' || true
import datetime
import json
import os
import re
import subprocess

WORKFLOW_DIR = ".localdev/workflow"


def parse_iso(ts):
    if ts.endswith("Z"):
        ts = ts[:-1] + "+00:00"
    return datetime.datetime.fromisoformat(ts).timestamp()


def project_files(paths):
    """The paths in the project: under the ledger's folder, or the git worktree of the session."""
    roots = [os.getcwd()]
    try:
        roots.append(subprocess.run(
            ["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True, timeout=2,
            cwd=os.environ.get("AGENTIC_HOOK_CWD") or None,
        ).stdout.strip())
    except Exception:
        pass
    norm = lambda p: os.path.normcase(os.path.realpath(p)).replace("\\", "/").rstrip("/") + "/"
    roots = [norm(r) for r in roots if r]
    return [p for p in paths if any(norm(p).startswith(r) for r in roots)]


def scan_transcript(transcript_path):
    """Returns (written_files, todo_written, first_ts, parsed_any, builders)."""
    builders = set()  # tool call ids: a transcript can hold the same call twice
    written_files = set()
    todo_written = False
    first_ts = None
    parsed_any = False
    with open(transcript_path) as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except Exception:
                continue
            if not isinstance(obj, dict):
                continue
            parsed_any = True

            ts = obj.get("timestamp")
            if ts and first_ts is None:
                try:
                    parse_iso(ts)  # validate before committing
                    first_ts = ts
                except Exception:
                    pass

            msg = obj.get("message")
            if not isinstance(msg, dict):
                continue
            content = msg.get("content")
            if not isinstance(content, list):
                continue
            for item in content:
                if not isinstance(item, dict):
                    continue
                if item.get("type") != "tool_use":
                    continue
                if item.get("name") in ("Agent", "Task"):
                    task = item.get("input")
                    role = task.get("subagent_type") if isinstance(task, dict) else None
                    if isinstance(role, str) and role.split(":")[-1].startswith("builder"):
                        builders.add(item.get("id"))
                    continue
                if item.get("name") not in ("Write", "Edit", "MultiEdit", "NotebookEdit"):
                    continue
                tool_input = item.get("input")
                if not isinstance(tool_input, dict):
                    continue
                fp = tool_input.get("file_path") or tool_input.get("notebook_path")
                if not fp or not isinstance(fp, str):
                    continue
                norm = os.path.normpath(fp)
                if os.sep == "\\":  # Windows: compare with forward slashes
                    norm = norm.replace("\\", "/")
                if "/.localdev/" in norm or norm.startswith(".localdev/"):
                    if norm.endswith("/todo.md") or norm == "todo.md":
                        todo_written = True
                    continue  # ledger writes don't count toward the file signal
                if "/private/tmp/" in norm or "/tmp/claude-" in norm:
                    continue  # scratchpad writes don't count either (macOS, Linux)
                written_files.add(norm)

    return written_files, todo_written, first_ts, parsed_any, len(builders)


def main():
    try:
        raw = os.environ.get("HOOK_STDIN_JSON", "")
        payload = json.loads(raw) if raw.strip() else {}
    except Exception:
        payload = {}
    if not isinstance(payload, dict):
        payload = {}

    if payload.get("stop_hook_active"):
        return  # already continuing from a stop hook -- avoid loops

    if payload.get("agent_id"):
        return  # subagent call -- ledger hygiene belongs to the main thread

    if not os.path.isdir(WORKFLOW_DIR):
        return  # no framework state in this repo

    transcript_path = payload.get("transcript_path")
    if not transcript_path or not isinstance(transcript_path, str):
        return
    if not os.path.isfile(transcript_path):
        return

    try:
        written_files, todo_written, first_ts, parsed_any, builders = scan_transcript(transcript_path)
    except Exception:
        return  # never hard-fail on schema drift / IO errors

    if not parsed_any:
        return  # transcript was fully unreadable -- no signal, no warning

    candidates = []  # (rate-limit key, warning) for each problem that is true now

    # Check 1 -- [doing] card(s) left open, todo.md never touched this session.
    # A session that wrote no files did no card work, so it gets no nag.
    todo_path = os.path.join(WORKFLOW_DIR, "todo.md")
    doing_titles = []
    if os.path.isfile(todo_path):
        try:
            with open(todo_path) as fh:
                for raw_line in fh:
                    m = re.match(r"^## \[doing\]\s*(.*)", raw_line)
                    if m:
                        doing_titles.append(m.group(1).strip())
        except Exception:
            doing_titles = []
    if doing_titles and written_files and not todo_written:
        candidates.append((
            "doing|" + "|".join(doing_titles),
            "card(s) left [doing]: " + ", ".join(doing_titles)
            + " — move it to done.md when it is done, mark [blocked] with a blockers.md entry, or hand off",
        ))

    # Check 5 -- >=3 project files written or a builder at work, but the board does not show it.
    changed = project_files(written_files) if len(written_files) >= 3 else []
    if (len(changed) >= 3 or builders) and first_ts and not doing_titles:
        moved = False
        for name in ("todo.md", "done.md"):
            try:
                if os.path.getmtime(os.path.join(WORKFLOW_DIR, name)) >= parse_iso(first_ts):
                    moved = True
            except OSError:
                pass
        if not moved:
            candidates.append((
                "no-card-moved",
                (f"{len(changed)} files changed" if len(changed) >= 3 else f"{builders} builder task(s) started")
                + " but no card moved on the board — "
                "add a [doing] card to todo.md, or append the finished task to done.md",
            ))

    # Check 2 -- blockers.md / todo.md [blocked] consistency, both directions.
    blockers_path = os.path.join(WORKFLOW_DIR, "blockers.md")
    has_blocker_entries = False
    if os.path.isfile(blockers_path):
        try:
            with open(blockers_path) as fh:
                for raw_line in fh:
                    if re.match(r"^## [0-9]{4}-", raw_line):
                        has_blocker_entries = True
                        break
        except Exception:
            has_blocker_entries = False
    has_blocked_card = False
    if os.path.isfile(todo_path):
        try:
            with open(todo_path) as fh:
                for raw_line in fh:
                    if re.match(r"^## \[blocked\]", raw_line):
                        has_blocked_card = True
                        break
        except Exception:
            has_blocked_card = False
    if has_blocker_entries and not has_blocked_card:
        candidates.append(("blockers-no-card",
                           "blockers.md has entries but todo.md has no matching [blocked] card"))
    elif has_blocked_card and not has_blocker_entries:
        candidates.append(("card-no-blocker",
                           "todo.md has a [blocked] card but blockers.md has no entries"))

    # Checks 4-5 -- per-card checks over open cards.
    open_cards = []  # (title, verified_sha, is_full_tier)
    if os.path.isfile(todo_path):
        try:
            with open(todo_path) as fh:
                card = None
                for raw_line in fh:
                    m = re.match(r"^## \[(todo|doing|blocked)\]\s*(.*)", raw_line)
                    if m:
                        card = [m.group(2).strip(), None, False]
                        open_cards.append(card)
                        continue
                    if raw_line.startswith("## "):
                        card = None
                        continue
                    if card is None:
                        continue
                    vm = re.match(r"^-\s*Verified:\s*.*?@\s*([0-9a-fA-F]{4,40})\b", raw_line)
                    if vm:
                        card[1] = vm.group(1).lower()
                    if re.match(r"^-\s*Tier:\s*full\b", raw_line, re.IGNORECASE):
                        card[2] = True
        except Exception:
            open_cards = []

    if any(c[1] for c in open_cards):
        # HEAD of the folder where the session works. That folder can be a
        # linked worktree, and the ledger can be in the main checkout.
        head = None
        for git_cwd in (os.environ.get("AGENTIC_HOOK_CWD") or None, None):
            try:
                head = subprocess.run(
                    ["git", "rev-parse", "--short", "HEAD"],
                    capture_output=True, text=True, timeout=2, cwd=git_cwd,
                ).stdout.strip().lower() or None
            except Exception:
                head = None
            if head:
                break
        if head:
            for title, sha, _ in open_cards:
                if sha and not (sha.startswith(head) or head.startswith(sha)):
                    candidates.append((
                        f"verified|{title}|{sha}|{head}",
                        f"card \"{title}\" verified at {sha}, HEAD is {head}"
                        " — re-run its checks or update Verified",
                    ))

    full_titles = [c[0] for c in open_cards if c[2]]
    if full_titles and first_ts:
        try:
            session_start = parse_iso(first_ts)
        except Exception:
            session_start = None
        if session_start is not None:
            logged = False
            decisions_path = os.path.join(WORKFLOW_DIR, "decisions.tsv")
            if os.path.isfile(decisions_path):
                try:
                    with open(decisions_path) as fh:
                        for raw_line in fh:
                            cell = raw_line.split("\t", 1)[0].strip()
                            try:
                                if parse_iso(cell) >= session_start:
                                    logged = True
                                    break
                            except Exception:
                                continue
                except Exception:
                    logged = False
            if not logged:
                for title in full_titles:
                    candidates.append((
                        f"decision|{title}",
                        f"full-tier card \"{title}\" has no decisions.tsv row this session"
                        " — log one: ledger-append.sh decision <phase> <decision> <why> <evidence> <result>",
                    ))

    # State: {"fired": {session: [keys]}, "pending_by": session}. One list per
    # session, so a second session in the same repository does not reset it.
    session_key = payload.get("session_id") or transcript_path
    state_path = os.path.join(WORKFLOW_DIR, ".audit-nag-state.json")
    try:
        with open(state_path) as fh:
            state = json.load(fh)
        fired_by = state.get("fired")
        if isinstance(fired_by, list):  # the state of an older version: one session
            fired_by = {str(state.get("session")): fired_by}
        if not isinstance(fired_by, dict):
            raise ValueError
        pending_by = state.get("pending_by")
    except Exception:
        fired_by, pending_by = {}, None
    fired = set(fired_by.pop(session_key, None) or [])

    def save_state():
        fired_by[session_key] = sorted(fired)
        for old in list(fired_by)[:-20]:  # keep the 20 sessions that stopped last
            del fired_by[old]
        try:
            with open(state_path, "w") as fh:
                json.dump({"fired": fired_by, "pending_by": pending_by}, fh)
        except Exception:
            pass

    pending_path = os.path.join(WORKFLOW_DIR, "_audit-pending.md")
    if not candidates:
        # Nothing is wrong now. Remove the pending file that this session
        # wrote, so the next session does not get a warning that is fixed.
        if pending_by == session_key:
            pending_by = None
            try:
                os.remove(pending_path)
            except OSError:
                pass
            save_state()
        return

    def body(items):
        return "ACTION REQUIRED\n\n" + "\n".join(f"- {w}" for _, w in items) + "\n"

    try:
        with open(pending_path, "w") as fh:
            fh.write(body(candidates))
        pending_by = session_key
    except Exception:
        pass

    fresh = [(k, w) for k, w in candidates if k not in fired]
    fired.update(k for k, _ in fresh)
    save_state()
    if not fresh:
        return  # each warning goes to the same turn once per session

    print(json.dumps({
        "hookSpecificOutput": {
            "hookEventName": "Stop",
            # The user often sees only the last message of a turn. Without this
            # line, a short ledger note took the place of the report.
            "additionalContext": body(fresh) + "\nAfter the ledger update, end with the result of your report "
            "again (what was done, what the user must do), not with a note about the ledger.",
        }
    }))


try:
    main()
except Exception:
    pass
PYEOF

exit 0
