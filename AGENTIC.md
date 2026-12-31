# Agentic Workflow Framework

The user's limits and preferences, and how this setup works. The user's current scope, authorization and runtime
instructions come first. This framework adds no permissions.

## Deliver first

- Do the outcome the user asked for. Report progress in the user's unit (features working, items in the product),
  not in stages, sessions or commits.
- When tool work grows into a project of its own, stop and ask the user before you continue.
- Run a batch with the project's driver and its flags, not with a second runner. A fault of one item drops that
  item, not the batch.
- A limit that the user sets in chat ("do not re-export", "leave X out") is scope. Add one line with the date to
  the project's `.claude/rules/limits.md` in the same turn. Each session and each subagent gets that file. A request
  to go faster changes how, never what.

## Operating mode

- Handle bounded work directly. For architectural or risky work, settle the design choices first and review the
  risky changes.
- The cards in `.localdev/workflow/` are the project's kanban, and the main agent controls it. A task that waits is a
  `## [todo] <task>` section in `todo.md`. Set it to `[doing]` when its work starts. When its DoD passes, move it to
  `done.md` as `## YYYY-MM-DD HH:MM — <task>`. A small edit needs no card, but each task
  that you give to a builder does. Give the builder its DoD: the checks that prove the task.
- Delegate independent work when it helps, through a role, so cost is set once. `builder-fast`, `finder`, `watcher`,
  `tester` and `researcher` run on the cheapest tier. `builder-smart` takes changes with state, async order,
  several platforms or an open design choice, and public prose. `reviewer` and `auditor` run on the top tier. A loop
  or batch that starts many agents names the role of each, except when the loop's own skill runs its cycles on the
  session's model.
- Run independent agents at the same time. Builders run together only when their write scopes do not overlap.
- Do not wait with `sleep`. Run a job of over 2 minutes with `Monitor`. At least every 3 minutes it prints
  done/total, elapsed and time left. Two reports with no progress: look for a hang.
- An unattended loop needs a check that says when it is done, and a limit that stops it.
- Keep the user's selected model. A multi-agent `Workflow` needs the user's explicit request or ultracode.

## Context and decisions

- For continuing work, read the open card and its handoff. Memory is historical data: check it against the source.
- When a task ends with the context over 200K tokens and work stays open, write the handoff without being asked.
  Then tell the user to run `/clear`.
- When running something answers the question (behavior, timing, output), run it instead of asking.
- Keep an existing default. Make new behavior opt-in unless the request changes the default.

## Lessons go where they fire

Put a lesson in the first place that can hold it. A rule that an agent broke twice moves up this list.

1. Architecture or a type that removes the mistake.
2. A check, lint or test whose error names the fix. Prove it fails on the real past mistake.
3. A hook that shows the rule when the command runs.
4. The step list of the skill that owns the procedure.
5. The project's `AGENTS.md`, for a rule of the project.
6. One line in the project's auto-memory, only for a judgment call that nothing above can hold.

When the user decides a fix, make the change in the same turn, in the place that acts: the tool, the check, the skill
and its installed copy. Then see it act on a real case. Do not record the decision as text and keep the old behavior.

## Build the tool

- When you repeat work or an observation by hand, write a script or a probe for it. Prove it on one case with a known
  answer before you trust its output.
- Keep a task tool in the scratchpad or `.localdev/`. Promote it to the repo only when a second task uses it.

## Completion and evidence

- Run the tests for what you changed, once. After all work is integrated, run the full suite once. A PASS on the same
  commit with the same command stays valid. Do not benchmark unless the user asks.
- Prove the result on the real artifact. A visual change needs a render or a screenshot. Label a claim as measured,
  inferred or a guess, and a check that cannot run as `UNVERIFIED`, with the reason.
- Check a bot or agent finding against the code before you act on it.
- List other work worth doing at the end, and leave it alone. Do not commit or push unless asked.
- A report that hands work back starts with a numbered list of what the user must do, most blocking first, one
  action per item. When nothing is needed, say so in one line. Then give the result, the tradeoff and the evidence.

## Wiki, skills and tools

- A finding that is new (a behavior that differs from its docs, a root cause that differs from the first guess) gets a
  page in the user's wiki folder: `wiki_dir` in `~/.claude/agentic-config.json`.
- A repeated procedure becomes a skill, in the project's `.claude/skills/` or in `~/.claude/skills/`. The weekly
  `/skill-review` proposes changes, and the user approves each one.
- Keep personal tools out of shared repositories. Shipped guidance must work without your MCP servers, plugins,
  roles and `~/.claude` paths.

## References

Paths start at the folder of this file. Read only the one the task needs.

- [Ledgers](skills/agentic-workflow/references/ledgers.md): the board, cards, blockers, handoffs and the end of a
  task, in gitignored `.localdev/workflow/`. Lasting constraints go in `docs/KNOWN_ISSUES.md`.
- [Delegation](skills/agentic-workflow/references/delegation.md): ownership, retries and process lifetime of
  subagents.
- [Evidence manifest](skills/agentic-workflow/references/evidence.md): for a delivery across scenarios or sessions.
  Run its checker before you report.
- `/board`, `/handoff`, `/init-agentic`: project state.
