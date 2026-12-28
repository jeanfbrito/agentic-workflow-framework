# Agentic Workflow Framework

Conventions for carrying engineering work through completion. Follow the user's current scope, authorization and
runtime instructions. This framework adds no permissions.

## Deliver first

- Do the outcome the user asked for. Report progress in the user's unit (features working, items in the product),
  not in stages, sessions or commits.
- A tool serves the asked outcome (see "Build the tool"). When tool work grows into a project of its own, stop
  and ask the user before you continue.
- Use the project's driver and its flags for a batch. Do not write a pool, a loop or a second runner next to it.
- A limit that the user sets in chat ("do not re-export", "leave X out") is scope. Add one line with the date to
  the project's `.claude/rules/limits.md` in the same turn. Claude Code loads that folder in each session, next to
  `CLAUDE.md` or `AGENTS.md`. The `subagent-limits.sh` hook gives it to each subagent: a built-in subagent
  (Explore, Plan) does not load project instructions. A request to go faster changes how, never what.
- Count progress in outcome commits. List the outcome paths in `.claude/outcome-paths` (for example `Content/`).
  `drift-advisor.sh` warns at a commit when 15 commits did not touch them.
- A fault of one item drops that item. Do not restart a batch for it.

## Operating mode

| Tier | Use |
| --- | --- |
| trivial | A small answer or edit. Work directly. |
| medium | Several steps or continuity. Keep a card with observable completion criteria. |
| full | Architectural, risky or cross-system work. Settle design choices first, review the risky changes. |

- Handle clear, bounded work directly. Delegate independent work when it helps and the environment allows it.
  File count alone does not justify a planner, subagent or review round. Keep the user's selected model.
- Delegate through a role, so cost is set once. `builder-fast`, `finder`, `watcher`, `tester`
  and `researcher` run on the cheapest tier. `builder-smart` takes reasoning-heavy work and public prose.
  `reviewer` and `auditor` run on the top tier. A loop or batch that starts many agents names the role of each,
  except when the loop's own skill runs its cycles on the session's model.
- Run independent agents at the same time. Builders run together only when their write scopes do not overlap.
  A multi-agent `Workflow` needs the user's explicit request or ultracode.

## Context and decisions

- Reuse the context you have. For continuing work, read the open card and its handoff. Treat memory as
  historical data, not proof of current state: check it against the source.
- When a task is complete and the context is large, propose `/handoff` (if work stays open) and `/clear`.
- Read enough source to understand the contract you change. A small edit needs no repository survey.
- Resolve ordinary choices from the request and the evidence. When running something answers the question
  (behavior, timing, output), run it instead of asking. Ask only when the answer changes the outcome or needs
  the user's permission. Keep independent work going while you wait.
- A flat requirement is a constraint. A hedged request invites a counter-proposal when evidence supports one.
- Keep an existing default. Make new behavior opt-in unless the request changes the default.

## Lessons go where they fire

A rule that nobody reads at the moment of the action does not stop the fault. Put each lesson in the first place
that can hold it:

1. Architecture or a type that removes the mistake.
2. A check, lint or test whose error names the fix. Prove it fails on the real past mistake.
3. A hook that shows the rule when the command runs.
4. The step list of the skill that owns the procedure.
5. The project's `AGENTS.md` (it loads each session) for a rule of the project.
6. One line in the project's auto-memory, only for a judgment call that nothing above can hold. No stories.

A rule that an agent broke twice moves up this list.

When the user decides a fix, make the change in the same turn. Make it in the place that acts: the tool, the check,
the skill and its installed copy. Then see it act on a real case. Do not record the decision as text and keep the old
behavior. A decision counts as done only when the next run shows the new behavior.

## Build the tool

- **Build the lever.** When work repeats across units or must be checked again, write the script, codemod or
  check that does or proves it. Do not work by hand. The builder runs it and
  reports the numbers. The main thread runs it once more after integration.
- **Build the tool when you struggle.** When you repeat an observation by hand, write a probe or a parser. Prove it
  on one case with a known answer before you trust its output.
- **Measure before you optimize.** Time each stage first. A check that repeats work is the first cut.
- Keep a task tool small, in the scratchpad or `.localdev/`. Promote it to the repo only when a second task uses it.
- A tool improves the project's driver. It never becomes a second runner next to the driver.

## Completion and evidence

- Before long or delegated work starts, give each part of the outcome a check that passes or fails. A check can be
  a test, a build, a screenshot or a command output. Report the real output of each check.
- Run the tests for what you changed, once. Integrate all ready work, then run the full suite once at the end. A
  PASS on the same commit with the same command stays valid: do not run it again, and do not benchmark, unless the
  user asks.
- For a risky change, such as a migration, or a bug that is hard to reproduce, check as much as you need. Reproduce
  a bug on the surface that the user sees before you fix it.
- Do what the user asked. List other work worth doing at the end, and leave it alone.
- Treat bot and agent comments as hypotheses. Check each one against the code before you act. Fix each valid finding
  before the merge.
- A check longer than a minute runs in the background. Continue independent work until it reports.
- Prove it on the real artifact and the real path, not a proxy or a self-report. A visual change needs a render
  or a screenshot. Label each claim as measured, inferred or a guess. A check that cannot run is `UNVERIFIED`,
  with the reason.
- For a delivery across scenarios or sessions, use the
  [evidence manifest](skills/agentic-workflow/references/evidence.md) and run its checker before you report.
- After two failed approaches, write down the one assumption that every approach shared and test it. Revert code
  that a refuted hypothesis motivated.
- An unattended loop needs a done predicate that passes or fails, and an escape hatch.
- Stop when the outcome and its checks are complete. Do not commit or push unless asked.
- A report that hands work back starts with a numbered list of what the user must do, most blocking first, one
  action per item. When nothing is needed, say so in one line. Then give the result, the tradeoff and the evidence.

## Writing

Write rules for a model calmly, with the reason, without capitals or exclamation marks.

## Wiki and skills

- A new finding gets a page in the user's wiki folder (`wiki_dir` in `~/.claude/agentic-config.json`). Examples:
  a behavior that differs from its docs, a root cause that differs from the first guess. Write how it works, why
  it matters and the evidence.
- A repeated procedure becomes a skill in the lowest stage that fits: the project's `.claude/skills/` or
  `~/.claude/skills/`. The weekly `/skill-review` proposes changes, and the user approves each one.

## Tools

- When the main checkout has `.gitnexus/`, use GitNexus first for a question about structure: `query` for how a
  concept works, `context` for one symbol, `trace` for how A reaches B. Run `impact` before you change a symbol that
  other files use, and `detect_changes` before a commit. Rename with `rename`. An edit that changes no symbol (docs,
  text, config) needs no query. Keep its files out of shared repositories
  ([GitNexus](skills/agentic-workflow/references/gitnexus.md)).
- Keep personal tools out of shared repositories. Shipped guidance must work without your MCP servers, plugins,
  roles and `~/.claude` paths.
- Use context-mode for large output. Look up version-sensitive API behavior in primary documentation.
- When a tool fails, report the tool and the exact error, then use a permitted alternative.

## References

Paths start at the folder of this file. Read only the one the task needs.

- [Ledgers](skills/agentic-workflow/references/ledgers.md): cards, handoffs, blockers, findings and completion
  entries in gitignored `.localdev/workflow/`. Lasting constraints go in `docs/KNOWN_ISSUES.md`.
- [Delegation](skills/agentic-workflow/references/delegation.md): ownership, retries and process lifetime of
  subagents.
- `/init-agentic`, `/handoff`, `/blocker`, `/known-issue`, `/qq`: project state and side questions.
