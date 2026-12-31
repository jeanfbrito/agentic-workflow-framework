---
description: Initialize the project's task board, ledgers and known-issue record while preserving existing content.
---

Create what is missing, and keep each existing file as it is:

- `.localdev/workflow/` with `todo.md`, `done.md`, `blockers.md` and `findings.md`, each with its heading only, and the
  folder `handoffs/`.
- `docs/KNOWN_ISSUES.md` with a heading and a comment that shows the entry format: status, workaround, affected files,
  reference.

In a git repository, make sure that git ignores `.localdev/` and does not ignore `docs/KNOWN_ISSUES.md`. If the ignore
rules conflict, report the conflict and do not rewrite them.

Report what you created and what was there.
