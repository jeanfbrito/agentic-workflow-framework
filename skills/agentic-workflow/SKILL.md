---
name: "agentic-workflow"
description: "Manage the task board (kanban), handoffs, and delegation for work spanning sessions or agents."
---

# Agentic Workflow

`AGENTIC.md` has the rules. If it is not in context, read the copy of this
installation. In a global install, that is `~/.claude/AGENTIC.md`. In a plugin or a
source checkout, it is `../../AGENTIC.md` from this folder.

Read only the reference that the task needs:

- [Ledgers](references/ledgers.md): the board, cards, blockers, handoffs and the
  end of a task. When the user asks to stop, to pause, or "how much until we can
  stop", follow "Pause / stop" there.
- [Delegation](references/delegation.md): before you give work to a subagent.
- [Evidence](references/evidence.md): a delivery across scenarios or sessions. Run
  its checker before you report completion.
- [Publication evidence](references/publication-evidence.md): proof for the final
  commit. Capture the state before the run.

This skill gives no permissions.
