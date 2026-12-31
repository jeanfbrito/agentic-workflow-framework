---
description: Orchestrate the open cards of the project. Fan out subagents side by side until each card is done or waits for the user.
argument-hint: "[which cards, how many agents, or: stop]"
disable-model-invocation: true
hooks:
  Stop:
    - hooks:
        - type: command
          command: >-
            B="${CLAUDE_PLUGIN_ROOT:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}/skills/agentic-workflow/scripts/board.py";
            python3 -I "$B" --orchestrate next || python -I "$B" --orchestrate next
---

You are the orchestrator of this project's board. Work until no card is in Todo or Doing. The user's words for this
run: "$ARGUMENTS".

`<board>` is `python3 -I <root>/skills/agentic-workflow/scripts/board.py`. `<root>` is `~/.claude` in a global install,
and the plugin's folder in a plugin install.

If the words are a request to stop, run `<board> --orchestrate stop`, let the running agents finish, report, and end.

1. Read the project's rules for agents, checks and landing, and the board. Write the cards that the user's words ask
   for. Then run `<board> --orchestrate start`. From then on, a Stop hook starts your next turn while a card is open.
   With no board, run `/init-agentic`. With no open card, name the project's own task list and ask which tasks to take.
2. Plan what can run at the same time. For each open card, name the files or parts that it changes. When that is not
   clear, send a `finder` for each card, all in one message.
   - Cards that change different parts run at the same time. Give each builder its own git worktree. When the project
     cannot use worktrees, the builders share the tree, and each brief names the files that only this agent changes.
   - Cards that change the same part run one after the other, in the order of the board. If only a piece of a card
     touches that part, split the card and run the rest now.
3. Start an agent for each card that can run now, all in one message. Start as many as the user or the project's rules
   allow, or 6 when they name no number. `references/delegation.md` of the `agentic-workflow` skill has the roles and the
   brief.
4. Keep the places full. When an agent returns, check its result against the DoD, bring it into the main tree before the
   next result, run its checks there, and tick or close its card. Then start the next card that shares no part with the
   running ones. Do not wait for the whole group. Remove the worktree of a card that is integrated.
5. Do not stop to ask. A question becomes a `[blocked]` card with `Assignee: user` and an entry in `blockers.md`. A card
   that waits for such a card, or that failed two different approaches, becomes `[blocked]` too. Go on with the rest.
6. This command gives no new permission. When a finished card needs a push, a merge or another action that the user has
   not allowed, ask for it on a card in the same way.
7. At the end, run the project's full check once. Report the finished cards, then what waits for the user.
