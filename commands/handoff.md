---
description: Write a cross-session handoff for the current task, so the next session can resume with full context
argument-hint: [task-name]
---

Write `.localdev/workflow/handoffs/$ARGUMENTS.md`. If `$ARGUMENTS` is empty, make a short kebab-case name from the task. Do
not ask for one.

1. If this task has a handoff, update that file, also when its name differs. Ask the user only when the file with this
   name is about another task.
2. Write only what happened in this session, with exact paths, names and decisions. The next session starts from this
   file. Leave out "Did not work" when nothing failed.

```markdown
# <task>

## Status
<completed work and relevant decisions>
Verified: <live|test|type-check|UNVERIFIED> @ <short-sha>

## Did not work
- <approach>: <exact reason or error message>

## Next
- [ ] <next action>

## Open questions
<questions or None>

## Unpushed work
<each local branch with no remote copy, its worktree, and the backup path, or None>

## Files touched
- <path>
```

3. In `todo.md`, set the card of the task to `[todo]`, or to `[blocked]` with a `blockers.md` entry, and add the line `- Handoff: <path>`. If the task has no
   card, add one.
4. Report the path.
