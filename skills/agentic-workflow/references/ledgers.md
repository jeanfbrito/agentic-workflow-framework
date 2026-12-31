# Project Working State

The state of a project is in `.localdev/workflow/`, which git ignores.
`/init-agentic` creates it.

## Board

The cards are the kanban of the project. The main agent (the main thread)
controls the board: it writes, orders, assigns and moves the cards. A subagent
does the work of one card and returns the result. It does not edit the board.

| Column | Where the card is | When it moves there |
|---|---|---|
| Todo | `todo.md`, `[todo]` | A task is waiting, or its work stopped with a handoff |
| Doing | `todo.md`, `[doing]` | The work starts |
| Blocked | `todo.md`, `[blocked]`, with a `blockers.md` entry | The task needs a decision or an external change |
| Waiting for you | The same, with `Assignee: user` | Only the user can decide it or do it |
| Done | `done.md` | The DoD passes |

- When the user lists several tasks, write one card for each before you start.
- The order in `todo.md` is the priority. Take the top `[todo]` card that waits
  for no other card, unless the user names one.
- Keep one `[doing]` card for each agent that works, also for a small task that you
  give to a builder. `Assignee` names the agent.
- Put each question to the user on a card with `Assignee: user`, not only in a handoff or a
  report. When the user asks what is left, name these cards first.
- `/board` shows the columns as a page. `/agentic-orchestrate` works
  through the open cards with agents side by side, until each one is done or blocked.

## Cards

Each heading in `todo.md` starts with `[todo]`, `[doing]` or `[blocked]`. The board
does not show a heading without one.

```markdown
## [doing] <task title>
- Assignee: main-thread
- Attempts: 0/2
- DoD: <the result that you can observe, and the checks that prove it>
- Deps: none
- Actions: <what the user allowed or forbade: commit, push, PR, comments, merge>
- Verified: <live|test|type-check|UNVERIFIED> @ <short-sha>
- [x] <a finished step>
- [ ] <the next step>
```

- Write the steps when a card has 3 or more, in the order of the work. Tick each one
  when it is done, not all at the end: the status line and `/board` show the count
  and the next step. A step is a result ("the parser reads dates"), not a tool call.
- Update `Verified` after each check run. The Stop hook warns when its sha is
  not HEAD.
- `Attempts` counts failed approaches. After two, find the root constraint and
  write the new approach on the card before you try again.
- For a delivery across scenarios or sessions, use an
  [evidence manifest](evidence.md). Add its path and the hash of the original
  requirements to the card.

## Blockers

Write a blocker only when the task cannot continue. If the choice is reversible
and has a safe default, take the default and say so. Continue the independent
work.

```markdown
## YYYY-MM-DD HH:MM — <summary>
- Context: <task and current work>
- Blocker: <what the evidence does not answer>
- What I need: <decision or external change>
- Default if no answer: <action>
- Files involved: <paths>
```

Start the heading with the date, because the SessionStart hook finds the entry by
it. Remove the entry when the blocker is gone.

## Pause / stop

1. Reach a checkpoint: the checks pass, and no change is half applied.
2. Run `/handoff`. It also moves the card.

"Hand off, but leave it stable" is one instruction: do both steps.

## Done

1. Compare the result with the original DoD. Name each `UNVERIFIED` check and
   each exclusion that the user approved. Do not call a smaller scope complete.
   With a manifest, run the evidence checker.
2. Remove the card from `todo.md`, and remove its handoff.
3. Append an entry to `done.md`. Keep it short: `Links` has the details.
4. If the card names an external ticket, move the ticket too and link the PR or
   the commit. When the user's rules ask for approval first, list the
   transitions in the report.

```markdown
## YYYY-MM-DD HH:MM — <task title>
- Summary: <result, and what is not proved>
- Links: <commit, PR, document, or none>
- Verified: <live|test|type-check|UNVERIFIED> @ <short-sha or none>
```

Append to `done.md` and `findings.md` with
`bash ~/.claude/hooks/ledger-append.sh done|findings` (entry on stdin), which locks the
file. In a plugin install, the script is `scripts/ledger-append.sh` in the plugin's folder.
In a linked git worktree, run it from the main checkout, or the entry goes away with the
worktree. Search `done.md`. Do not read it whole.

## Other files

- `findings.md`: temporary evidence that other work needs. Before you clean it,
  move what is still useful to the handoff. Keep the notes of other tasks.
- `docs/KNOWN_ISSUES.md`: lasting limits of a platform or a dependency, with the
  status, the workaround, the files and a reference.
- `decisions.tsv`: in a full-tier or unattended run, one row for each fork, pivot,
  revert or checkpoint, with a pointer to the evidence. Write it with
  `ledger-append.sh decision <phase> <decision> <why> <evidence> <result>`. The Stop
  hook asks for a row when a card has the line `- Tier: full`.

## Work that cannot be pushed yet

Keep it on named local branches. At each stop, back them up with
`git bundle create` to a folder outside the repo. List each branch and the bundle
path in the handoff under `Unpushed work`. Without that list, a cleanup can remove
the only copy.
