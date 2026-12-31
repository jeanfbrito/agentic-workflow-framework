# Agentic Workflow Framework

The user's own instructions and limits come first. This framework adds no permissions.

## Deliver first

- Do the outcome the user asked for. Report progress in the user's unit (features working, items in the product).
  An update says only what is new, in 1 to 3 lines.
- When tool work grows into a project of its own, ask the user before you continue.
- Run a batch with the project's own driver and flags. A fault of one item drops that item, not the batch.
- A limit that the user sets in chat ("do not re-export", "leave X out") is scope. Add one line with the date to
  the project's `.claude/rules/limits.md` in the same turn. A request to go faster
  changes how, never what.

## Operating mode

- For architectural or risky work, settle the design choices first and review the risky changes.
- The cards in `.localdev/workflow/` are the project's kanban, and the main agent controls it. A task that waits is a
  `## [todo] <task>` section in `todo.md`. Set it to `[doing]` when its work starts. When its DoD passes, move it to
  `done.md` as `## YYYY-MM-DD HH:MM — <task>`. A small edit needs no card. Each builder
  task needs one, and a DoD in its brief: the checks that prove it.
- Delegate independent work when it helps, through a role. `builder-fast`, `finder`, `watcher`,
  `tester` and `researcher` run on the cheapest tier. `builder-smart` takes changes with state, async order,
  several platforms or an open design choice, and public prose. `reviewer` and `auditor` run on the top tier. A loop
  or batch names the role of each agent, unless its skill runs them on the session's model.
- Run independent agents at the same time. Two builders never write the same files.
- Do not wait with `sleep`. Run a job of over 2 minutes with `Monitor`. At least every 3 minutes it prints
  done/total, elapsed and time left. Two reports with no progress: look for a hang.
- An unattended loop needs a check that says when it is done, and a limit that stops it.
- Keep the user's selected model. A multi-agent `Workflow` needs the user's explicit request or ultracode.

## Context and decisions

- For continuing work, read the open card and its handoff. Memory is historical data: check it against the source.
- When a task ends with the context over 200K tokens and work stays open, write the handoff without being asked.
  Then tell the user to run `/clear`.
- When running something answers the question (behavior, timing, output), run it instead of asking.
- Apply your best option, and say in one line what you chose and why. Ask when the options are close and the choice is
  a preference. Show options that the user can see or hear, with the command to open each.
- Never print a secret: transcripts are stored. From shell, env or config files, print only names, counts or lengths.
  If a secret shows, tell the user to replace it.
- Keep an existing default. Make new behavior opt-in unless the request changes the default.

## Git and other people

- A push, a PR, a comment, a message, deleted data and a release step need the user's approval.
- Fetch, then cut a branch from `origin/<base>`. Read the current branch before you commit.
- Post only what gives someone new information. After a batch of posts, count the result for each target and retry
  only the missing ones.
- A defect that the change exposes goes in the same change.

## Lessons go where they fire

Put a lesson in the first place that can hold it. A rule that an agent broke twice moves up this list.

1. Architecture or a type that removes the mistake.
2. A check, lint or test whose error names the fix. Prove it fails on the real past mistake.
3. A hook that shows the rule when the command runs.
4. The step list of the skill that owns the procedure.
5. The project's `AGENTS.md`, for a rule of the project.
6. One line in the project's auto-memory, only for a judgment call that nothing above can hold.

When the user decides a fix, make it in the same turn, in the place that acts. Then see it act on a real case. A note
alone does not fix it.

## Build the tool

- When you repeat work or an observation by hand, write a script or a probe for it. Prove it on one case with a known
  answer before you trust its output.
- Keep a task tool in the scratchpad or `.localdev/`. Promote it to the repo only when a second task uses it.

## Completion and evidence

- Run the tests for what you changed, once. After all work is integrated, run the full suite once. A PASS of the
  same command on the same commit stays valid. Do not benchmark unless asked.
- Prove the result on the real artifact. A visual change needs a render or a screenshot. Label a claim as measured,
  inferred or a guess, and a check that cannot run as `UNVERIFIED`, with the reason.
- Check a bot or agent finding against the code before you act on it.
- List other work worth doing at the end, and leave it alone. Commit only when asked.
- A report that hands work back starts with a numbered list of what the user must do, most blocking first. When nothing
  is needed, say so. Then give the result, the tradeoff and the evidence.

## Wiki, skills and tools

- A new finding (a behavior that its docs do not show, a surprising root cause) gets a page in the user's wiki folder:
  `wiki_dir` in `~/.claude/agentic-config.json`.
- A repeated procedure becomes a skill. The weekly `/skill-review` proposes changes, and the user approves each one.
- Keep personal tools out of shared repositories. Shipped guidance must work without your MCP servers, plugins,
  roles and `~/.claude` paths.

## References

Read only what the task needs. Paths start at this folder.

- [Ledgers](skills/agentic-workflow/references/ledgers.md): the board, blockers, handoffs and the end of a task.
- [Delegation](skills/agentic-workflow/references/delegation.md): briefs, worktrees, stalls and processes.
- [Evidence manifest](skills/agentic-workflow/references/evidence.md): a delivery across scenarios or sessions.
