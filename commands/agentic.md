---
description: Carry a task through completion with proportionate planning and project continuity.
argument-hint: "[task description] [--tier=trivial|medium|full]"
---

Complete `$ARGUMENTS` under the rules of `AGENTIC.md`. If the task has no `--tier`, infer it from the ambiguity, the
risk and the length of the work:

- `trivial`: an answer or a small edit. No card.
- `medium`: a `[doing]` card with a DoD that you can observe, and focused checks.
- `full`: the same card. Also settle the design choices first, plan the dependencies and review the risky changes.

1. Reuse the open card and its handoff. If the task needs a card and the project has no ledgers, run `/init-agentic`.
2. Implement, run the focused checks and fix what your change broke. If the user asked to see it run, run it.
3. Ask only for a decision that you cannot make or a permission that you do not have. Continue the independent work
   while you wait. A tier gives no permission for external actions.
4. Move the card to Done and report the result with its evidence. If a check cannot run, name the gap. Do not report
   a partial result as verified.
