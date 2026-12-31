# Delegation

Delegate independent work when it helps. The user does not need to ask. Keep a
small task, or steps that depend on each other, with one agent. Two things need
the user: a multi-agent Workflow, and any action that the session does not
already authorize. A subagent has the permissions of the session, not more.

## Roles

Each role sets its own model and tools. The roles are options, not a pipeline.
Add a review or a test for a specific risk or request, not for each card.

| Role | Use it for |
| --- | --- |
| planner | An unclear architecture or a risky design choice. Returns a brief, writes no code. |
| builder-fast | A small, clear fix or feature, or one fully specified change across many files. |
| builder-smart | A change with state, async order, several platforms or an open design choice, from the first attempt. Also a failed builder-fast attempt, or prose for a public repo. |
| finder | A bounded, read-only question about where code is and what calls it. |
| researcher | Primary sources for an API, a library, a CLI or a platform. |
| reviewer | An independent judgment on a risky diff. |
| tester | Combined checks after integration, or proof that a builder could not get. |
| auditor | The root constraint, after two failed approaches. |
| watcher | A finite noisy command, or a digest of a log file. |

## Brief

Each task that you give to a builder has a card on the board. The agent sees only the
brief. Copy the block and fill it. Take numbers and names
from a printout of the source, not from memory. Name only tools that the role has.

```
Outcome: <one sentence; the observable result>
Base: <repo, branch or commit, worktree yes/no>
Read first: <the project's agent guide, the card, the paths>
Setup: <the project's worktree or environment steps, in order>
Owns: <the files or folders this agent may write; nothing else>
Constraints: <locks, shared folders, commands that must not run, defaults that stay>
Actions: <what the user allowed or forbade: commit, push, PR, comments>
DoD: <each check with the exact flags of the real run; targeted to the change>
Time budget: <wall-clock; at the budget, stop and report partial work>
Report: changed paths; each check as "command -> result line"; open issues; what
is not proved; text for the card. No attribution lines.
```

- An agent in its own worktree starts from the default branch. When the work
  builds on another branch, give the commit and tell the agent to move to it first.
- Give a scout (finder, researcher) one bounded question, the files to read and a
  search budget.
- With an [evidence manifest](evidence.md), add its path and the scenario IDs.

## Shared trees and worktrees

- On a shared tree, each writer owns different files. No worker runs `git stash`,
  `reset`, `checkout` or another command that can overwrite the work of others.
- When the write scopes overlap, run the work in sequence or in isolated worktrees.
  A worktree gives no permission to commit or push.
- Claude Code puts agent worktrees in `.claude/worktrees/`, inside the main checkout.
  A test runner, linter or search at the repo root reads those copies too. Exclude
  the folder, for example `npx vitest run --exclude '.claude/**'`, or in the
  project's own test and lint configuration.
- Isolation can fail. On Windows, deep paths stop with "Filename too long". A large
  Git LFS repo copies gigabytes for each worktree. Then use the project's worktree
  script, or `GIT_LFS_SKIP_SMUDGE=1 git worktree add <short path>`. Copy the
  untracked files that the tests need, and give the agent the path in its brief.

## Dispatch and wait

- Start independent agents at the same time. Scouts can always run together. Testers
  and watchers can when their commands share no ports, build output or other state.
  Builders can when their write scopes do not overlap.
- Completion comes as a notification. Do not poll. Continue the independent work.
- Send a follow-up or a failure diagnosis to the same agent while its context is
  useful.
- At its time budget, a worker lands what passes and reports the rest as partial. If
  no report comes, send a stop order that names what to keep. Merge what passed, and
  make a card for the rest.
- `builder-smart` has a turn cap. When it stops there, send one message: land what
  passes, then report. Give the rest to a new worker with a smaller brief, because a
  resumed worker pays for its full context again on each turn.

## Stalls and failures

- A worker that is silent for long is stalled. Check its state first, and look for a
  permission request that waits for the user. Then send one bounded probe or a
  narrower brief. Do not add broad permissions to end a stall. If the approvals cannot
  reach the user, do the work in the main thread.
- After two failed approaches, diagnose before the next one, with an auditor when it
  helps. Use a larger model only when the evidence shows that the model is the limit.
- In auto mode, Claude Code can deny a call with "a hook changed this call's input".
  Send the call again with exactly the input that the denial shows, and add no field.
  Do not put a hook's text into a first call. If the exact repeat is denied, do the
  work in the main thread and tell the user, who can leave auto mode with Shift+Tab.

## Processes

- The main thread owns long-lived servers. Keep a server running when the user asked
  for it. A watcher does not own servers or watch other agents.
- A worker stops only a process that it started. For another one, find first which
  agent uses it (`lsof -i :<port>`, or the parent process), and wait for that agent.
- Do not merge into a tree that a running process reads, and do not edit its scripts.
  Wait for the run to end, or run it in a worktree.
- A job of more than 2 minutes runs with `Monitor`, or in the background with a `Monitor`
  on its log. It prints one line for each step and a sign of life at least every 3
  minutes: done/total, elapsed, time left. It also prints each failure and its end. A
  `Monitor` ends after 30 minutes at most: start it again when the job still runs. When
  two reports show no progress, look at the process, then fix or stop it.
- For a long remote wait such as CI, the main thread runs a `Monitor` that prints each
  finished job and a sign of life every 3 minutes, and exits on completion or at a deadline. `gh run watch` and `gh pr checks --watch` wait
  forever on a hung job. Poll `gh run view <id> --json status,jobs`, and exit also when
  one job runs for more than twice its normal time, from its `startedAt`.

## Results

- A PASS with a changed flag, a smaller input or a default configuration is a
  different check. It is not the result of the real run.
- Integrate every ready branch, then run the checks one time for the batch. A PASS of
  the same command on the same commit needs no rerun.
- The main thread updates the board and completes the remaining work.

## Runs with many workers

For one coordinator that keeps several workers busy for hours:

- Let code do the routing. A function reads the board, starts the ready tasks, sends a
  finished result to its next step and reminds a stalled worker. Run it after each event
  and on a sweep, every 30 seconds to 2 minutes. The coordinator keeps the decisions:
  split a task, approve a plan, merge, ask the user.
- Send a message only after the turn of its receiver ends. Keep a message that cannot go
  now, and send it later. Never drop it.
- An ended turn is not a finished task. The worker can wait for another worker or for a
  background command, and it keeps its task. Remind it at most two times. Then the
  coordinator wakes it or gives the task to another worker.
- A worker does not wait in a command for another worker. It says in one line what it
  waits for, and ends its turn.
- A task that a reviewer sends back goes to a worker other than that reviewer. Get the review from another
  model than the author's, or from a new session of the same model.
- Before a build starts, compare its files with the files of the open builds. When they
  share a file, the build waits.
- The task state in the runtime is the truth, not the worker's screen. When an open task
  has an idle worker for a long time, read its last message and decide.
- Measure the normal time of each kind of step. Set its time budget to about two times
  the 90th percentile.
