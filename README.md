# Agentic Workflow Framework

Lightweight task continuity and optional agent coordination for Claude Code.

---

## Working conventions

Handle clear, bounded work directly. Add planning, continuity, and authorized
delegation when they help the task. Continue through the requested outcome and
focused checks without a routine planning approval or repeated test round.

Open work is a kanban. Each task is a card in `.localdev/workflow/`, and the main
agent moves it through todo, doing, blocked and done. A subagent does the work of
one card and does not edit the board. A small edit needs no card. A card with
three or more steps has a checklist, which the agent ticks as it works. `/board`
shows the cards as a page. To see the current card in your terminal, see
[Card in the status line](#card-in-the-status-line).

`AGENTIC.md` contains the shared guidance. It tells the agent to get your approval
for a push, a PR, a comment, a message, deleted data and a release step, never to
print a secret, and to report the progress of a long job. Your own instructions
come first. Detailed
[ledger formats](skills/agentic-workflow/references/ledgers.md) and
[delegation mechanics](skills/agentic-workflow/references/delegation.md) are
loaded only when needed. Skills have concise descriptions for their actual use
cases; file counts and ordinary engineering keywords do not force a pipeline.

---

## What this installs

- **1 entry document** (`~/.claude/AGENTIC.md`) -- shared guidance imported via `CLAUDE.md`, with conditional references packaged inside the workflow skill.
- **The subagent definitions** in `~/.claude/agents/`: planner, auditor, reviewer, builder-smart, builder-fast, finder, researcher, tester, watcher
- **The slash commands** in `~/.claude/commands/`: `/agentic`, `/agentic-orchestrate`, `/init-agentic`, `/handoff`, `/board`
- **The hook scripts** of `hooks/`, in `~/.claude/hooks/`, and **one `settings.json` hook entry** for each row of this table. The list of entries is `HOOKS` in `scripts/agentic-settings.py`.

  | Event | Hook | What it does |
  | --- | --- | --- |
  | SessionStart | `session-scan.sh` | Gives a budgeted digest of the ledger |
  | SessionStart | `skill-review-nudge.sh` | Starts the weekly skill measurement and points to a new report |
  | PreCompact | `pre-compact.sh` | Saves a snapshot of the in-flight cards |
  | Stop | `stop-ledger-audit.sh` | Audits the board: a `[doing]` card that the session did not update, a blocker with no card, a `Verified` commit that is not HEAD, a full-tier card with no decision row, or 3 or more changed files (or a builder task) with no card. Each warning shows one time per session |
  | Stop | `stall-advisor.sh` | Names a background command that wrote nothing for 5 minutes (`STALL_MINUTES`), once an hour |
  | UserPromptSubmit | `limit-phrase-advisor.sh` | Advises to save a limit that the user sets in chat to `.claude/rules/limits.md`, one time per session for the same text (opt-in: the file exists) |
  | SubagentStart | `subagent-limits.sh` | Adds `.claude/rules/limits.md` to the context of each subagent, of each type (opt-in: the file exists) |
  | PostToolUse, PostToolUseFailure (Bash) | `test-run-advisor.sh` | Advises a background run after a foreground test or type-check run of 60 s or more |
  | PostToolUse, PostToolUseFailure (Bash) | `poll-advisor.sh` | Tells an agent, also a subagent, how to wait without `sleep` after a call that slept for 20 s or more. Tells the main agent to use `Monitor` after a call of 2 minutes or more |
  | PreToolUse (Bash, PowerShell) | `windows-shell-guard.sh` | On Windows only: refuses `python -` with no stdin, and advises on `ln -s` and `/` arguments in Git Bash |
  | PreToolUse (Bash) | `format-check-advisor.sh` | Names the files that fail the format check before a commit or push |
  | PostToolUse (Bash) | `context-advisor.sh` | After a commit, a PR merge or a completion entry, asks for a handoff and a fresh session when the context is over 200K tokens (`AGENTIC_CONTEXT_TOKENS`) |
  | PreToolUse (Agent) | `role-advisor.sh` | Names the roles one time per session, when a subagent has no role and no model |
  | PreToolUse (Edit, Write, MultiEdit, Bash) | `harness-leak-advisor.sh` | Flags a personal tool that a shared repository names |
  | PostToolUseFailure (Bash) | `struggle-advisor.sh` | Advises a task tool after repeated command failures |

- **1 utility script** (`~/.claude/hooks/ledger-append.sh`) -- lock-guarded `done.md`/`findings.md` appends and `decisions.tsv` rows. It is installed alongside the hooks but not wired to a hook event itself. The shared library `agentic-python.sh` and the two plugin-only hooks (`inject-agentic-context.sh`, `allow-workflow-paths.sh`) are installed the same way, and `settings.json` does not run them.
- **1 `CLAUDE.md` import line** -- `@AGENTIC.md` so the spec loads globally in every Claude Code session
- **The skills of `skills/`** in `~/.claude/skills/`: agentic-workflow, harness-leak-review, and skill-review. The `commit-msg` hook of this repository uses the companion `asd-ste100` skill from [jeanfbrito/agent-skills](https://github.com/jeanfbrito/agent-skills) (`npx skills add jeanfbrito/agent-skills -s asd-ste100 -g`)
- **3 permission globs** in `~/.claude/settings.json`: `Edit(...)` for `.localdev/workflow/**`, `.localdev/workflow/handoffs/**`, and `docs/KNOWN_ISSUES.md`. An `Edit` rule covers every file-editing tool

---

## Wiki and weekly skill review

The framework asks each user for a **wiki folder**: an Obsidian vault or any
folder of Markdown notes. When Claude finds something new during work, it
writes a page there that teaches the mechanism. Set the folder in one of these
ways. Each one writes `~/.claude/agentic-config.json`, which a reinstall keeps:

- `./install.sh` asks for it, or pass `./install.sh --wiki-dir=PATH`.
- `python3 ~/.claude/skills/skill-review/scripts/skill_review.py config --wiki-dir PATH`
- Plugin installs have no installer prompt. The session-start hook tells
  Claude to ask, once per day, until you set the folder.

Optional settings: `--proven-dir PATH` (your repo of promoted skills) and
`--wiki-ignore "Daily,Logs"` (wiki subfolders that are logs, not pages).

Once every 7 days, the session-start hook runs a local measurement in the
background. It reads your Claude Code transcripts on this machine and writes a
report page into `<wiki>/Skill Reviews/`. The report shows:

- each skill, command, and plugin skill that actually ran (a real `Skill` call
  or a typed `/name`, not a name in text), grouped by stage.
- wiki pages written, and sessions that saved a lesson but wrote no page
  (missed wikis).
- hooks that timed out or could not start, by project. Such a guard lets the
  call run, so the session-start line names them too.
- how often each hook advice came, and in how many transcripts it came 3 or
  more times. Such advice is wrong, or the agent does not follow it.

Run `/skill-review` to sort the skills into keep, merge, promote, or retire.
Nothing changes until you approve. Retired skills move to
`~/.claude/skills/.trash/`.

Skill stages: **project** (`<repo>/.claude/skills/`) → **trial**
(`~/.claude/skills/`, a plain folder) → **proven** (your skills repo, symlinked
in), after use in 2 or more weeks.

---

## Operational Tools

Some roles use these external tools:

- **[context7](https://github.com/upstash/context7)** — primary documentation for uncertain or version-sensitive API and CLI behavior. The planner, auditor, researcher and both builders have it.
- **[context-mode](https://github.com/mksglu/context-mode)** — the researcher indexes and searches long pages with it. No other role has it, because it cuts the long results of an agent that has one of its tools.

These are optional and not bundled. `install.sh` names each one that is missing. To install them:

```sh
claude plugin marketplace add anthropics/claude-plugins-official && claude plugin install context7@claude-plugins-official
claude plugin marketplace add mksglu/context-mode && claude plugin install context-mode@context-mode
```

Report tool failures and any evidence gaps, then use an available, permitted alternative.

---

## Install

**Option 0: Claude Code plugin marketplace (no cloning)**

```text
/plugin marketplace add jeanfbrito/agentic-workflow-framework
/plugin install agentic-workflow-framework@agentic-workflow-framework
```

Then run `/reload-plugins` or start a new session, which loads the hooks, slash commands, agents, and skills. No shell step is required.

The plugin sandbox cannot edit `~/.claude/CLAUDE.md` or `settings.json`, so the plugin closes those two gaps with its own hooks:

- **Always-on conventions**: a SessionStart hook injects `AGENTIC.md` into every session's context (it no-ops when the shell installer's `@AGENTIC.md` import is present, so nothing loads twice). A file over 9,500 bytes arrives in parts, because Claude Code replaces a hook output over 10,000 characters with a short preview.
- **Permissions**: a PreToolUse hook auto-allows Write/Edit on `.localdev/workflow/**` and `docs/KNOWN_ISSUES.md` of the current project, mirroring the permission globs `install.sh` grants. Symlinks are resolved first. All other paths follow the normal permission flow.

Both paths land on the same conventions but wire them up differently: the plugin path relies on its own hooks (context injection, permission auto-allow) since it cannot touch `~/.claude/CLAUDE.md` or `settings.json`; the shell path instead writes the `@AGENTIC.md` import into `CLAUDE.md` and the permission globs directly into `settings.json`. Same end behavior via different mechanisms.

Use one install path, not both. The plugin runs its hooks from its own folder, so with both installs each hook runs two times. The shell installer prints a warning when the plugin is installed and enabled.

To work on the framework, use the shell installer: the installed files are links into your clone, so an edit is live at once. A plugin install is a fixed copy of one version. To try the plugin path with your current code, start one session with `claude --plugin-dir <path to your clone>`. If the plugin is also installed, keep it disabled.

**Option 1: clone and run**

```sh
git clone https://github.com/jeanfbrito/agentic-workflow-framework.git ~/agentic-workflow-framework
cd ~/agentic-workflow-framework
./install.sh
```

Pass `--yes` / `-y` to skip the confirmation prompt.

The installer links the framework files into `~/.claude/` (symlinks to this clone),
so a `git pull` updates the install. Do not move or delete the clone, because the links
point into it. A branch switch in the clone also changes what Claude loads.
Pass `--copy` to copy the files instead. Then the install does not change until you run
the installer again. On Windows, the link install requires Developer Mode.

When `CLAUDE_CONFIG_DIR` is set, `install.sh`, `verify.sh` and `uninstall.sh` use that folder
in place of `~/.claude/`. An option that the installer does not know stops it with an error.

> The agent-driven self-installer has been retired (its embedded file copies drifted from the source of truth). Use the plugin marketplace path or the shell installer above.

**Requirements:** bash, git, and Python 3.8 or later. `jq` is optional. Without it,
`subagent-limits.sh`, `windows-shell-guard.sh` and each `*-advisor.sh` hook except
`harness-leak-advisor.sh` stay silent.

The installer checks these tools and the two plugins of [Operational Tools](#operational-tools).
Each missing one gives a `MISSING` line with the command that installs it, so an agent that runs
the installer can install the tool. Without git or Python, the installer stops before it changes
anything. The other tools are optional, and the summary lists them.

### Windows

The installer, the hooks and `verify.sh` run in **Git Bash** (from Git for Windows).
Claude Code on Windows uses Git Bash to run hooks, so this is the shell you have already.
MSYS2 and Cygwin bash also work. PowerShell and `cmd.exe` are not supported.

1. Turn on **Developer Mode**: Settings > System > For developers > Developer Mode.
   Windows lets you make symlinks only in Developer Mode, and the installer links
   by default. Without it, `./install.sh` stops before it changes anything and tells
   you what to do. `./install.sh --copy` does not need it.

2. Install Python 3 and, optionally, jq:

   ```sh
   winget install Python.Python.3.12
   winget install jqlang.jq
   ```

3. Clone and run the installer from Git Bash, the same as on macOS and Linux:

   ```sh
   git clone https://github.com/jeanfbrito/agentic-workflow-framework.git ~/agentic-workflow-framework
   cd ~/agentic-workflow-framework
   ./install.sh
   ```

What is different on Windows, and what the framework does about it:

| Windows behavior | What the framework does |
| --- | --- |
| `python3` is often the Microsoft Store alias. It prints "Python was not found" and exits 9009. | `hooks/agentic-python.sh` finds a real Python 3 (`python3`, then `python`, then `py -3`). It saves the path in `~/.claude/.agentic-python`, so later hook runs start no search. Set `AGENTIC_PYTHON` to choose an interpreter. |
| Python reads and writes files in the ANSI code page (cp1252). | The hooks run Python in UTF-8 mode (`PYTHONUTF8=1`). The scripts open files with `encoding="utf-8"`. |
| `ln -s` in Git Bash makes a copy with no warning. A real symlink needs Developer Mode. | The link install requires Developer Mode and makes real symlinks (`winsymlinks:nativestrict`). It checks this before the first link, so it never makes a copy without telling you. |
| Git for Windows checks out with CRLF line endings. | `.gitattributes` keeps every file LF. |
| Hook payloads give paths with backslashes. | The path checks compare with forward slashes on Windows. |

Skill steps tell Claude to run `python3 ...`. If `python3` is the Store alias, the installer
prints a two-line command that makes `~/bin/python3` start the real interpreter. Git Bash
puts `~/bin` first on `PATH`. You can also turn off the alias in Settings > Apps > Advanced
app settings > App execution aliases.

On macOS and Linux, none of this runs: `agentic-python.sh` does not change `python3` and
starts no process, and the link install uses plain `ln -sfn`. CI runs `install.sh`, `verify.sh` and `uninstall.sh` on Ubuntu,
Windows and macOS.

---

## Uninstall

```sh
./uninstall.sh
```

Removes the framework files, installed skills, and permission globs. By default this is a surgical strip: it removes only the framework's hook entries, permission globs, and `@AGENTIC.md` import, preserving anything else you've added to `CLAUDE.md` or `settings.json` since installing. A hook entry is the framework's only when its command names a hook file in the Claude config folder (`~/.claude/hooks/<file>`). The hooks of other tools stay. Links stay removable after you move the clone. Pass `--restore-backup` to instead wholesale-restore `CLAUDE.md` and `settings.json` from the pre-install backup snapshot, discarding all edits made since install. Does not remove the `~/.claude/agents/`, `~/.claude/commands/`, `~/.claude/hooks/`, or `~/.claude/skills/` directories themselves.

---

## Model mapping

These aliases configure delegated Claude Code roles. They do not change the
main conversation's selected model or require delegation.

- **Inherit** (rides the session model) -- Planner: the general. It plans and does not fight, on the model the session already runs.
- **Fable** (strongest model) -- Auditor: the outside expert. The orchestrator calls it only after two failed approaches, so a stronger model diagnoses what the lower tier missed.
- **Opus** -- Reviewer and builder-smart: the officers. The Reviewer is the quality gate on risky diffs. builder-smart takes the changes with state, async order, several platforms or an open design choice, the failed builder-fast attempts, and prose that goes to a public repo.
- **Haiku** (fast model, effort high) -- builder-fast, Finder, Researcher, Tester, and Watcher: the soldiers and scouts. They are cheap, and many run in parallel. builder-fast takes small, clear fixes and repeated edits.
- **Sonnet** -- no role. In the 2026-10 A/B below, Haiku and Opus did better than Sonnet in this framework.

Why these tiers (prices as of 2026-10): subagent spend is mostly cached input,
and Opus and Sonnet charge the same for a cache read. On real subagent loops,
Opus costs about 1.35x to 1.7x Sonnet, not the 2x of the list price. So the
low-volume judgment roles (Reviewer, Auditor) move up a tier for little money.
Haiku costs 20x less than Sonnet. Above a 100K-token prompt, the Haiku price
goes up 5x, so the scouts keep their tool budgets and short prompts.

Why builder-fast runs on Haiku (A/B, 2026-10-10): 3 real builder briefs ran
again on 7 model and effort arms. A blind judge ranked the results. Opus
medium ranked first (mean rank 2.0) at $2.21 per 3 tasks. Haiku high ranked
second (3.0) at $0.52. Sonnet medium, the old builder-fast, ranked last (5.17)
at $0.97, and Sonnet high did not do better. Haiku needs 3 to 4 times more
turns, so one Haiku builder is slower. Builders that run in parallel hide that
cost. In one observed job, Opus with Haiku workers finished in about a fifth of
the time of Opus alone, at about the same cost. Haiku was weaker on prose for
a public repo, so that work goes to builder-smart.

Which builder gets the work (A/B, 2026-12-30, 21 runs): 3 real changes were
built again from their old commit, and tests that the builders did not see
graded them. Opus 5.6 was right in 8 of 8 runs, in 5 to 6 minutes, at $0.74 to
$1.20 a run. On the change with overlapping async events, Haiku passed 2 to 5
of 7 checks in 4 runs. With the "walk your change" text that builder-fast now
has, it passed 5 to 7 in 5 runs, and 1 of the 5 was fully right. It took 4 to
10 minutes, so it was not faster than Opus. On a change with a limit and 3
platforms, 1 of 2 Haiku runs was right. On a small fix, Haiku was right in 2 of
2 runs, in 2 to 3 minutes, for $0.04. So the kind of change selects the
builder. The "walk your change" text gave Opus no gain, so builder-smart does
not have it.

When a new model generation arrives, measure before you change a role:

- `python3 scripts/role-spend.py --whatif` reads your local subagent
  transcripts. It shows the model that each role ran on, where the spend is,
  and what each role would cost on each current model. It also shows the
  working hours, the tool calls per turn and the context that each role starts
  with. It counts the main sessions too, and `--top 10` lists the 10 most
  expensive single runs.
- `python3 scripts/role-ab.py check|run|judge|report spec.json` replays real
  briefs for one role on several models. Each arm runs in its own git
  worktree. A grader that you write runs the checks, and a blind judge ranks
  the arms. The docstring describes the spec format.

---

## Runtime file layout

```
project-root/
├── .localdev/                      # /init-agentic makes sure that git ignores it
│   └── workflow/
│       ├── todo.md                 # open cards of the kanban: [todo], [doing], [blocked]
│       ├── done.md                 # completed cards
│       ├── board.html              # the page that /board writes
│       ├── blockers.md             # decisions or external changes that a card waits for
│       ├── findings.md             # temporary evidence that other work needs
│       ├── decisions.tsv           # choices of a full-tier or unattended run
│       └── handoffs/
│           └── <task-name>.md      # cross-session continuation
└── docs/
    └── KNOWN_ISSUES.md             # committed -- permanent project knowledge
```

---

## Slash commands

| Command | Summary |
|---|---|
| `/agentic <task> [--tier=trivial\|medium\|full]` | Front door for any non-trivial task. Tier is inferred automatically. |
| `/init-agentic` | Scaffold `.localdev/workflow/` + `docs/KNOWN_ISSUES.md` in the current project. |
| `/agentic-orchestrate [which cards, how many agents]` | Fan out subagents over the open cards, side by side, until each card is done or waits for you. `/agentic-orchestrate stop` ends the run. It also ends after 5 turns in which no card changed. |
| `/handoff <task-name>` | Write a cross-session handoff from current session context. |
| `/board` | Show the cards of the project and its git worktrees as a kanban page: waiting for you, todo, doing, blocked and done. The agents move the cards as they work. |

### Card in the status line

Claude Code gives newer models no task list by default. The cards can take its place: the
status line shows the current card, the count of its finished steps and the next step.

```
▶ Add the tool check 1/3 · next: Check the plugins
```

The installer does not change your status line. To add the row, put this at the end of your
status line script. `$cwd` is `workspace.current_dir` of the JSON that the script gets:

```sh
printf '\n%s' "$(python3 -I ~/.claude/skills/agentic-workflow/scripts/board.py --line "$cwd" 2>/dev/null)"
```

The same call writes the page of `/board` again when a card changed. An open page loads itself
again every 5 seconds, except while a card is open or a column is scrolled.

---

## Customizing

Edit `AGENTIC.md` or any agent/command file in this repo. A link install uses the edit at once. After you add or remove a file, or with a `--copy` install, run `install.sh` again. The installer is idempotent. It overwrites the framework files and replaces the framework's own `settings.json` hook entries. It keeps the `CLAUDE.md` content and the hook entries of other tools. To add a hook, put the file in `hooks/`, add a row to `HOOKS` in `scripts/agentic-settings.py`, and add the same hook to `.claude-plugin/plugin.json`. `verify.sh` fails when the two lists differ.

---

## Example prompts

Define the outcome and any useful stopping boundary:

- `"Refactor the auth middleware to use the new token model. Preserve retry behavior and run the affected tests."`
- `"Find the rate-limiter's callers and explain the request path."`
- `"Leave a handoff — I'm picking this up tomorrow."`
- `"Investigate this production-only bug, implement the fix, and validate the behavior locally. Report any remaining production evidence gap."`

The task determines the needed workflow; these prompts do not automatically
dispatch agents or authorize production changes.

---

## Troubleshooting

- **Slash commands not appearing**: Ensure `~/.claude/commands/` exists and contains the `.md` files. Re-run `./install.sh --yes` if in doubt.
- **A hook does not fire**: Run `./verify.sh`. It names each hook entry that `settings.json` does not have. Run `./install.sh` again to put the entries back.
- **Verify the full installation**: `./verify.sh` from the repo root runs all checks (files, hooks, skills, permission globs, repo structure) and prints `[x]` / `[ ]` per item. Exit code 0 means everything is healthy.
- **Windows: "Python 3.8 or later is required"**: Only the Microsoft Store alias was found. Install Python (`winget install Python.Python.3.12`), open a new Git Bash, and run `./install.sh` again. To pick an interpreter, run `AGENTIC_PYTHON=/c/Python312/python.exe ./install.sh`.
- **Windows: hooks use an old Python after you upgrade it**: Delete `~/.claude/.agentic-python`. The next hook run finds the new interpreter.
- **Windows: `$'\r': command not found`**: The checkout has CRLF line endings, usually from a clone made before `.gitattributes` existed. Run `git rm -r --cached . && git reset --hard` in the repo (this discards uncommitted changes), then `./install.sh` again.
- **Reinstall doesn't overwrite backups**: By design. The named backup (`.bak.agentic-workflow-framework`) is a one-shot pre-installation snapshot. Delete it manually if you want a fresh baseline.

---

## License

MIT -- see [LICENSE](LICENSE).
