#!/usr/bin/env python3
"""Show the cards of the current project as a kanban page. Run it in the project folder.

It reads the ledgers in .localdev/workflow/ of the project and of its git worktrees, writes
.localdev/workflow/board.html and opens it. The ledgers stay the source, and it does not change them.

`board.py --line [folder]` is for a status line. It prints the [doing] card with its steps on one line, and nothing
when there is none. When board.html exists and is older than the ledgers, it also writes that page again.

`board.py --orchestrate start|stop|next` is for the command /agentic-orchestrate. `start` and `stop` turn a run on and off. `next` is the Stop
hook of that command: it starts the next turn while the run is on and a card is open.
"""
import hashlib
import html
import json
import os
import re
import subprocess
import sys
import time
import webbrowser
from pathlib import Path

WORKFLOW = Path(".localdev", "workflow")
CARD = re.compile(r"^## \[(todo|doing|blocked|done)\]\s*(.*)")
DATED = re.compile(r"^## (?:\[done\] )?(\d{4}-\d\d-\d\d)?(?: \d\d:\d\d)?[\s—–-]*(.*)")
STEP = re.compile(r"^- \[([ xX])\] +(.+)", re.M)
WAITING = re.compile(r"^- Assignee: *(?:the )?user\b", re.M | re.I)
MAX_SAME = 5
COLUMNS = {"waiting": "Waiting for you", "todo": "Todo", "doing": "Doing", "blocked": "Blocked", "done": "Done"}


def read(path):
    return path.read_text(encoding="utf-8", errors="replace") if path.is_file() else ""


def sections(text):
    """Return (H2 line, body) pairs. A heading in a code fence or an HTML comment is a template, not a card."""
    found, fenced = [], False
    for line in re.sub(r"<!--.*?-->", "", text, flags=re.S).splitlines():
        if line.lstrip().startswith("```") and "```" not in line.lstrip()[3:]:
            fenced = not fenced
        if line.startswith("## ") and not fenced:
            found.append((line, []))
        elif found:
            found[-1][1].append(line)
    return [(head, "\n".join(body).strip()) for head, body in found]


def ledger_folders(start):
    """The nearest folder with a ledger, up to the repository root, then the git worktrees with one."""
    folders = []
    for folder in (start, *start.parents):
        if (folder / WORKFLOW).is_dir():
            folders.append(folder)
            break
        if (folder / ".git").exists():
            break
    try:
        out = subprocess.run(["git", "worktree", "list", "--porcelain"], cwd=start, capture_output=True,
                             text=True, encoding="utf-8", timeout=10).stdout
    except (OSError, subprocess.SubprocessError):
        out = ""
    trees = [Path(line[9:]).resolve() for line in out.splitlines() if line.startswith("worktree ")]
    folders += [tree for tree in trees if (tree / WORKFLOW).is_dir()]
    # A worktree can link its .localdev to the main checkout: show that ledger once.
    unique = {(folder / WORKFLOW).resolve(): folder for folder in reversed(folders)}
    return list(reversed(unique.values())), (trees or folders or [start])[0].name


def collect(folder):
    """Return the cards of one ledger as (column, title, date, body), and the headings with no status."""
    ledger = folder / WORKFLOW
    blockers = "\n\n".join(f"{head}\n{body}" for head, body in sections(read(ledger / "blockers.md"))
                           if re.match(r"## \d{4}-", head))
    cards, untagged = [], []
    for head, body in sections(read(ledger / "todo.md")):
        match = CARD.match(head)
        if not match:
            untagged.append(head[3:])
            continue
        column = "waiting" if match[1] == "blocked" and WAITING.search(body) else match[1]
        if match[1] == "blocked" and blockers:
            body += f"\n\nAll entries of blockers.md:\n{blockers}"
        cards.append((column, match[2], "", body))
    linked = "\n".join(card[3] for card in cards)
    for path in sorted((ledger / "handoffs").glob("*.md")):
        if not re.search(r"(?<![\w.-])" + re.escape(path.name), linked):
            changed = time.strftime("%Y-%m-%d", time.localtime(path.stat().st_mtime))
            cards.append(("todo", f"{path.stem} (handoff with no card)", changed, read(path)))
    done = [(DATED.match(head), body) for head, body in sections(read(ledger / "done.md"))]
    # done.md is append-only, so its newest entry is the last one.
    cards += [("done", match[2], match[1] or "", body) for match, body in reversed(done)]
    return cards, untagged


def progress(body):
    """Return the count of finished steps, such as '2/5', and the first open step. Each is '' when there is none."""
    steps = STEP.findall(body)
    done = sum(mark != " " for mark, _ in steps)
    return f"{done}/{len(steps)}" if steps else "", next((text for mark, text in steps if mark == " "), "")


def status_line(folder):
    doing = [(title, *progress(body)) for column, title, _, body in collect(folder)[0] if column == "doing"]
    if not doing:
        return ""
    # With several cards, one with an open step says more than one with no steps.
    title, count, step = max(doing, key=lambda card: bool(card[2]))
    text = f"▶ {title} {count}".rstrip() + (f" · next: {step}" if step else "")
    text += f" · {len(doing) - 1} more in doing" if len(doing) > 1 else ""
    return re.sub(r"[\x00-\x1f\x7f]", "", text)  # a ledger from a cloned repository must not control the terminal


def orchestrate(action, folder):
    """Turn a run of /agentic-orchestrate on or off, or answer its Stop hook. Return the text to print."""
    run = folder / WORKFLOW / "orchestrate.json"
    # A date marks a handoff with no card. It is no task.
    cards = [f"[{column}] {title}" for column, title, date, _ in collect(folder)[0] if column in ("doing", "todo") and not date]
    if action == "stop":
        run.unlink(missing_ok=True)
        return "The run is off."
    if action == "start":
        if cards:
            run.write_text("{}", encoding="utf-8")
        return "\n".join([f"The run is on. {len(cards)} open cards:", *cards]) if cards else "No open card. The run is off."
    # shortcut: any background task holds the run, also a server that never ends. Read its type when that hurts.
    if not run.is_file() or json.load(sys.stdin).get("background_tasks"):
        return ""  # the end of a background task starts the next turn
    if not cards:
        run.unlink()
        return ""
    board = hashlib.sha256("".join(read(folder / WORKFLOW / name) for name in ("todo.md", "done.md")).encode()).hexdigest()
    old = json.loads(read(run))
    same = old.get("same", 0) + 1 if old.get("board") == board else 0
    if same >= MAX_SAME:
        run.unlink()
        return json.dumps({"systemMessage": f"/agentic-orchestrate stopped: no card changed in {MAX_SAME} turns. {len(cards)} cards are open."})
    run.write_text(json.dumps({"board": board, "same": same}), encoding="utf-8")
    return json.dumps({"decision": "block", "reason": "The /agentic-orchestrate run is on, and these cards are open:\n" + "\n".join(cards) + (
        "\nContinue as the orchestrator: start an agent, in its own worktree, for each card that shares no part with a "
        "running one, and close the finished ones on the board. A card that needs the user or cannot continue becomes "
        "[blocked], with the reason. If the user asked to stop, run board.py --orchestrate stop.")})


def page(project, ledgers):
    """ledgers: a list of (label, cards, untagged)."""
    esc, columns, notes = html.escape, "", ""
    for key, name in COLUMNS.items():
        mine = [(label, *card[1:]) for label, cards, _ in ledgers for card in cards if card[0] == key]
        if key == "done":
            mine.sort(key=lambda card: card[2], reverse=True)
        items = "".join(
            f"<details><summary>{esc(title)}<small>{esc(' · '.join(filter(None, (progress(body)[0], date, label))))}</small></summary>"
            f"<pre>{esc(body)}</pre></details>" for label, title, date, body in mine)
        columns += f"<section class={key}><h2>{name} <b>{len(mine)}</b></h2>{items or '<p>No cards</p>'}</section>"
    for label, _, untagged in ledgers:
        if untagged:
            notes += f"<p>Not shown, no status tag in todo.md{esc(f' ({label})' if label else '')}: "
            notes += f"{esc('; '.join(untagged))}</p>"
    return f"""<!DOCTYPE html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>{esc(project)} board</title>
<script>setInterval(()=>{{if(!document.querySelector("details[open]")&&
![...document.querySelectorAll("section")].some(s=>s.scrollTop))location.reload()}},5000)</script>
<style>
:root{{color-scheme:light dark;--page:light-dark(#f4f5f7,#16181c);--column:light-dark(#e6e8ed,#1f2227);
--card:light-dark(#fff,#2a2e35);--dim:light-dark(#5b6270,#9aa2b1)}}
*{{box-sizing:border-box}}body{{margin:0;padding:20px;background:var(--page);font:14px/1.4 system-ui,sans-serif}}
h1{{font-size:18px;margin:0 0 14px}}h2{{font-size:14px;margin:2px 4px 10px}}
small,b,p{{color:var(--dim);font-weight:400}}summary small{{display:block;font-size:12px}}
main{{display:grid;grid-template-columns:repeat(5,minmax(220px,1fr));gap:12px;overflow-x:auto;align-items:start}}
section{{background:var(--column);border-radius:8px;padding:10px;border-top:3px solid #8a93a3;
max-height:calc(100vh - 80px);overflow-y:auto}}
.waiting{{border-color:#d69e2e}}.doing{{border-color:#2b6cb0}}.blocked{{border-color:#c53030}}.done{{border-color:#2f855a}}
details{{background:var(--card);border-radius:6px;padding:8px 10px;margin:0 0 6px}}
summary{{cursor:pointer;overflow-wrap:anywhere}}
pre{{white-space:pre-wrap;overflow-wrap:anywhere;font:12px/1.45 ui-monospace,monospace}}
</style><h1>{esc(project)} <small>{time.strftime('%Y-%m-%d %H:%M')}</small></h1>
<main>{columns}</main>{notes}</html>
"""


def write_page(out, folders, project):
    ledgers = [("" if folder.name == project else folder.name, *collect(folder)) for folder in folders]
    # The page reloads itself, so it must never find a file that is half written.
    part = out.with_suffix(".part")
    part.write_text(page(project, ledgers), encoding="utf-8")
    part.replace(out)
    return ledgers


def main(argv=()):
    if argv[:1] == ["--orchestrate"]:
        # The agent can stand in a worktree or a subfolder: the project folder of the session wins.
        folders, _ = ledger_folders(Path(os.environ.get("CLAUDE_PROJECT_DIR") or ".").resolve())
        if not folders:
            sys.exit(0 if argv[1] == "next" else "No .localdev/workflow/ in this project. Run /init-agentic first.")
        sys.stdout.reconfigure(encoding="utf-8")
        print(orchestrate(argv[1], folders[0]))
        return
    line = argv[:1] == ["--line"]
    folders, project = ledger_folders(Path(argv[1] if line and argv[1:] else ".").resolve())
    if not folders:
        sys.exit(0 if line else "No .localdev/workflow/ in this project. Run /init-agentic first.")
    out = folders[0] / WORKFLOW / "board.html"
    if line:
        sys.stdout.reconfigure(encoding="utf-8")  # Windows: the default code page has no ▶
        print(status_line(folders[0]))
        changed = max((file.stat().st_mtime for folder in folders for file in (folder / WORKFLOW).glob("*.md")), default=0)
        if out.is_file() and out.stat().st_mtime < changed:
            write_page(out, folders, project)
        return
    ledgers = write_page(out, folders, project)
    total = {name: sum(card[0] == key for _, cards, _ in ledgers for card in cards) for key, name in COLUMNS.items()}
    print(", ".join(f"{name} {count}" for name, count in total.items()))
    print(out)
    webbrowser.open(out.as_uri())


if __name__ == "__main__":
    main(sys.argv[1:])
