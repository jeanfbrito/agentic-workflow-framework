---
description: Write a cross-session handoff for the current task, so the next session can resume with full context
argument-hint: [task-name]
---

Write a handoff file to `.localdev/workflow/handoffs/$ARGUMENTS.md` (where `$ARGUMENTS` is the task name).

If `$ARGUMENTS` is empty, make a short kebab-case slug from the task (e.g., `notification-grouping`, `calendar-sync-fix`). Do not ask for a name.

# Steps

1. Ensure `.localdev/workflow/handoffs/` exists — if not, create it.
2. If a handoff of the same task exists, update that file, also when its name differs from the slug. Ask the user only when the file with this name is about another task.
3. Write (or update) the file from the current session's context, with this template:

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

# Rules

- Fill in only what actually happened in this session. Do not fabricate or infer: the next session starts from this file.
- Use concrete paths, function names, and specific decisions — not vague summaries.
- Under "Did not work", list each approach that failed, so that the next session does not try it again. Leave the section out when nothing failed.
- If there are no open questions, write "None" — don't invent any.
- Report the path you wrote to.
