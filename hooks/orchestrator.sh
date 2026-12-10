#!/usr/bin/env bash
# Orchestrator — UserPromptSubmit reinforcement hook
# Performance: 1-2 forks on hot path (jq + grep), zero forks on skip path. ~5-15ms.
# Cost: injects ~25 tokens ONLY when the user prompt contains work verbs and
#       does NOT contain an opt-out phrase or framework slash command.
#
# The directive itself lives in ~/.claude/AGENTIC.md § Operating Mode. This
# hook points back to the workflow without prescribing a delegation pipeline.

set -u

input=$(cat)

# Extract the prompt field from the hook JSON. Without jq, a bash regex takes
# the prompt string as JSON wrote it, with no fork. The full JSON is not a
# safe fallback: it holds `cwd` and `transcript_path`, and a folder named
# "build" or "port" made every prompt look like work.
prompt_re='"prompt"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)"'
if command -v jq >/dev/null 2>&1; then
  prompt=$(jq -r '.prompt // ""' <<<"$input" 2>/dev/null) || prompt=$input
elif [[ $input =~ $prompt_re ]]; then
  # `\n` becomes a space, so a verb at the start of a line keeps its boundary.
  prompt=${BASH_REMATCH[1]//\\n/ }
else
  prompt=$input
fi

# Bypass list — opt-outs and framework slash commands handle their own mode.
# Pure bash substring match, zero forks.
for bypass in \
  "off orchestrator" \
  "orchestrator off" \
  "do it yourself" \
  "/agentic" \
  "/handoff" \
  "/blocker" \
  "/known-issue" \
  "/init-agentic"; do
  [[ "$prompt" == *"$bypass"* ]] && exit 0
done

# Skip short / conversational prompts — heuristic, cheap.
[ ${#prompt} -lt 20 ] && exit 0

# Match work verbs, English + Portuguese (case-insensitive, with explicit
# non-alpha boundaries for portability across BSD and GNU grep). Portuguese
# stems rely on the trailing [a-zA-Z]* to absorb conjugation suffixes, so
# short/common stems (mud-, cria/crie, altera/altere) are spelled out as
# literals instead of bare roots to avoid false positives (e.g. "muddle",
# "criteria", "alternative"). Single fork.
if printf '%s' "$prompt" | grep -Eiq '(^|[^a-zA-Z])(fix|implement|refactor|create|update|rename|migrate|build|patch|port|deploy|install|generate|rework|wire|scaffold|bootstrap|integrate|modify|rewrite|extend|add|remov|delete|change|write|convert|corrig|consert|arrum|ajust|cria|crie|criar|adicion|muda|mude|altera|altere|refator|escrev|atualiz|instal|constr(o|u)i|construa)[a-zA-Z]*([^a-zA-Z]|$)'; then
  echo "orchestrator: complete the requested outcome and focused checks within existing authorization. Use only the planning, context, and delegation the task needs. See AGENTIC.md § Operating Mode."
fi
