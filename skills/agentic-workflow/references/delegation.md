# Delegation

Handle clear, bounded work directly. Delegate independent work when it helps and
the runtime has subagents; the user does not need to ask. Keep work local when
delegation adds more coordination than useful independent work. Two things still need the user: a multi-agent
Workflow, and any action that the session does not already authorize. A
subagent has the permissions of the session, not more.

## Choosing a Role

Use the installed role's model and tool configuration; do not change the main
conversation's selected model. Read a role prompt only when using that role.

| Role | Useful for |
| --- | --- |
| planner | Material architectural ambiguity or risky design decisions; returns a brief, without coding or delegation. |
| builder-fast | A small, clear fix or feature and its focused proof, or a fully specified repetitive transformation. Independent briefs run in parallel. |
| builder-smart | A change with state, async order, several platforms or an open design choice, as the first choice and not only after a failure. Also a failed builder-fast attempt, or prose for a public repo. |
| finder | Bounded, read-only code location and call-chain questions. |
| researcher | Primary-source API, library, CLI, and platform research. |
| reviewer | Independent judgment on a risky diff. |
| tester | Combined integration checks, unavailable builder proof, or requested independent validation. |
| auditor | Root-constraint diagnosis after repeated failures. |
| watcher | A finite noisy command or a bounded logfile digest. |

These roles are options, not a pipeline every task must traverse. Reuse a
builder's passing evidence. Add independent review or testing for a specific
risk or request, rather than automatically repeating each card's checks.

## Briefs and Ownership

Give the agent a concrete outcome, known paths or graph query, file ownership,
constraints, focused verification, and an output shape. Scouts need a bounded
question and a search budget; builders need a verification budget: targeted
checks only. The main thread runs the full suite once, after integration. Either returns partial
findings and the unresolved gap when its budget is exhausted. Avoid dumping
unrelated conversation history. Copy numbers and names into the brief from a
printout of the source, not from memory, and name only tools that the role has.
An agent in its own worktree starts from the default branch: when the work
builds on another branch, give the commit and tell the agent to move to it first.

A brief carries these fields. Copy the block and fill it.

```
Outcome: <one sentence; the observable result>
Base: <repo, branch or commit, worktree yes/no>
Read first: <the project's agent guide, the card, the paths>
Setup: <the project's worktree or environment steps, in order>
Owns: <the files or folders this agent may write; nothing else>
Constraints: <locks, shared folders, commands that must not run, defaults that stay>
Actions: <independent action/status/source/scope records, without inferred permissions>
Evidence: <manifest path, original scenario IDs, requirements hash, owners and open conflicts>
Production command: <each check with the exact flags the real run uses>
Verification budget: <targeted checks for the changed code; the full suite only when the DoD names it>
Time budget: <wall-clock; at the budget, stop and report partial work>
Report: changed paths; each check as "command -> result line" (the exact
command beside each PASS); unresolved issues; evidence gaps; proposed ledger
entries. No commits outside the owned paths; no attribution lines.
```

Keep each evidence result bound to its original scenario and complete source identity.
Use the [manifest checker](evidence.md) for multi-scenario work.
A worker's reported PASS does not establish the log's meaning or grant action permission.
Batch ready integrations before checks. Reuse evidence only when its exact identity still matches.

A check run with a changed flag, a smaller map or a default configuration is a
different check. The worker reports it as such, and the main thread does not
take it as the production result.

Workers share responsibility with other contributors. Preserve their edits.
Serialize overlapping write scopes, or use real isolated worktrees if the
runtime supports them. On a shared tree, do not stash, reset, checkout, or run
other git operations that can overwrite another worker's changes. Isolation
does not authorize committing, pushing, or changing files outside the assignment.
The main thread owns task-state decisions; workers return proposed ledger entries.

Claude Code puts an agent worktree in `.claude/worktrees/`, inside the main
checkout. A test runner, a linter or a search that starts at the repo root
reads those copies too. The result then includes the unfinished work of other
agents. Exclude that folder from a check that runs in the main checkout, for
example `npx vitest run --exclude '.claude/**'`. The lasting fix is an exclude
in the project's own test and lint configuration.

Agent worktree isolation can fail. On Windows, a repo with deep paths stops with "Filename too long", and a large
Git LFS repo copies gigabytes for each worktree. Then use the project's own worktree script, if it has one (for
example a script that makes a short-path worktree with LFS pointers only). Give the agent that path in its brief.
If the project has no script, make the worktree by hand with `GIT_LFS_SKIP_SMUDGE=1 git worktree add <short path>`.
Copy the untracked files that the tests need (local machine settings) into the new worktree.

## Dispatch and Continuation

Dispatch independent subagent work at the same time. Read-only scouts (finder, researcher) can always run together.
Testers and watchers run together when their commands do not share ports,
build output, or other state. Builders run together when their write scopes do
not overlap. A split job finishes sooner. Choose each worker's role by its
part of the work, not by the number of workers. Use an isolated worktree for each
writer when the runtime supports it and the project can run its checks there.
Otherwise keep the write scopes separate on the shared tree. Keep a small task
local, and keep a sequential critical path on one agent. If the runtime
supports foreground dispatch, prefer it for a sole critical-path agent. Use the
active runtime's actual tool schema. Claude-specific flags and
message behavior are not portable to other runtimes.

Completion is notification-driven. Wait using the available runtime tool when
no independent work remains; avoid repeated polling. Reuse the same agent for
follow-ups and failure diagnosis when its context remains useful. Confirm how
that runtime resumes an idle agent instead of assuming a message starts a turn.

Each brief carries a time budget. A worker that reaches it stops. It lands what
passes and reports the rest as partial. When the budget passes without a report,
the main thread sends a stop order. The order names what to keep. It asks for
the report within minutes. Merge the work that passed its checks. Carry
the rest as a card. A worker that runs for hours without a report is a stall,
not progress.

`builder-smart` also has a hard turn cap (`maxTurns` in its frontmatter). Each
turn reads the full context again, so a long run costs more for each turn than
a short run. When a worker stops at its cap, send it one message: land what
passes, then report. Give the rest of the work to a new worker with a smaller
brief. Do not resume the worker to continue, because the resumed worker keeps
its full context.

For a stall, check the task's actual state, including pending permission requests,
then make one bounded probe or narrow the brief. A past permission incident is
not proof of the current cause. Never install blanket permissions to bypass a
stall. Keep work foreground/local if approvals cannot surface in the background.

After two failed approaches, diagnose before another implementation. Use an
auditor when useful. Escalate model capability only when the
evidence points to it as the constraint.

In auto mode, the classifier reviews a tool call as the model wrote it. When a
hook then changes the input, Claude Code denies the call, unless an allow rule
covers the tool. The denial says "a hook changed this call's input" and shows the input that the
hook produced. Send the call again with exactly that input: the same fields
and text, and no added field such as `run_in_background`. The hook's change is
then dropped and the call runs. Do not copy a hook's added text into a first
call, or the hook adds it two times. If the exact repeat is denied, do the work
in the main thread and tell the user, who can leave auto mode with Shift+Tab.
A hook that you write gives its change as advice in auto mode, not as a
changed input.

## Runs with many workers

These rules apply when one coordinator keeps several workers busy for hours. They come from one long run with
16 workers, and from the scheduler of orca-ensemble.

- Let code do the routine routing. A function reads the task states and the board, and gives the next step of each
  task. It starts the ready tasks, sends a finished result to its next step and reminds a stalled worker. The coordinator
  keeps the decisions: split a task, approve a plan, merge, ask the user. A coordinator that routes by hand loses
  results while it works on one step. In the run above, a task waited 2 hours after its two reviews passed.
- Run that function after each event and also on a sweep, every 30 seconds to 2 minutes. The sweep finds the events
  that the coordinator did not see.
- A task is ready when it is open and its dependencies are done.
- Do not type into a worker or the coordinator during its turn. Send a message only after its turn ends. If a
  message cannot go now, keep it and send it at the end of the turn or on the next sweep. Never drop it.
- An ended turn is not a finished task. A worker can end its turn while it waits for another worker or for a
  background command. It keeps its task. Remind it of the task at most two times, then tell the coordinator, which
  wakes the worker or gives the task to another worker.
- A worker does not wait in a command for another worker. It says in one line what it waits for and ends its turn.
- A task that a reviewer sends back goes to a worker other than that reviewer. Get a review from another model than
  the author. If no other model is free, use a new session of the same model.
- Before a build starts, compare the files that it will change with the files of the builds that are open. When they
  share a file, the build waits. A conflict found at merge time costs a full build and test cycle.
- The state of the task in the runtime is the source of truth. The screen of a worker is a fallback. When the
  runtime says that the task is open but the worker is idle for a long time, read its last message and decide.
- Measure the normal time of each kind of step in the run. Set the time budget of each kind to about two times its
  90th percentile.

## Processes and Results

The main thread owns long-lived servers in a process session that survives
agent completion. A watcher handles finite jobs or logfile digests; it does not
own server lifetime or poll other agents. Preserve a requested running server.

A worker stops or kills only a process that it started. A worker can need to
stop another process, such as a dev app, a debug port or a test server. Then
first find which agent uses that process, with `lsof -i :<port>` or the
process's parent. When
another agent uses it, wait for that agent to end. In one run a demo agent
was told to quit the dev app on a shared debug port. It killed the app of a
running loop cycle, and that cycle lost its live check.

Do not merge into a tree that a running process reads. Do not edit its scripts
either. A runtime that loads scripts lazily mixes the versions, and the run
fails with errors that the settled tree does not have. Wait for the run
to end, or run it in a worktree.

Match the waiting mechanism to the length of the wait. A watcher suits a job that
finishes within the attention it can hold; on a multi-minute remote wait such as
CI it tends to return early while reporting that it is still monitoring. Run
those from the main thread as a backgrounded command that exits on completion or
at a deadline, and let the exit notification arrive. Do not use `gh run watch` or
`gh pr checks --watch` there without a limit: they wait forever on a hung job.
Poll `gh run view <id> --json status,jobs`, and exit also when one job runs for
more than twice its normal time. Measure from its `startedAt`, so that time in
the runner queue does not count.

For larger fan-outs, make dependencies and result formats explicit. Use a
Workflow tool only if it exists and its use is authorized: the user asked for
it, or ultracode is on for the session. No fan-out threshold is an automatic
opt-in.

Return changed paths, checks and outcomes, unresolved issues, and evidence gaps.
Quote the exact command beside each PASS line. A PASS from a simpler
configuration (a default flag, a smaller map, a stub) is not the result. The
main thread integrates every ready branch, then runs the checks one time for the
batch, with the production flags. A PASS of the same command on the same commit
needs no rerun. Then it completes the remaining requested work and closes the
task once its completion criteria are met.
