#!/usr/bin/env bash
# Format-check advisor — PreToolUse hook on Bash.
#
# CI can run a format check that the linter does not cover. On Rocket.Chat
# PR #43785, oxlint passed, and CI failed on `yarn format:check` (oxfmt) for
# four files. Before a `git commit` or `git push`, this hook runs the repo's
# formatter in check mode on the files that the commit or push can include,
# and names the files that fail. It never blocks.
#
# Runs only when the package.json at the repo root has a `format:check` script
# that calls oxfmt or prettier. Skips: subagent calls (agent_id in the payload),
# other commands, no changed files, missing jq, a formatter that names none of
# the files (for example, not installed), a check that takes more than 15 s.
# Test seam: FORMAT_ADVISOR_TOOL replaces the formatter command.

set -u

input=$(cat)
command -v jq >/dev/null 2>&1 || exit 0

[ -n "$(jq -r '.agent_id // empty' <<<"$input" 2>/dev/null)" ] && exit 0

cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null)
action=$(printf '%s' "$cmd" | grep -Eo '(^|[;&|( ])git( -C [^ ]+)? (push|commit)( |$)' | head -n 1 | grep -Eo 'push|commit')
[ -n "$action" ] || exit 0

cwd=$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)
[ -n "$cwd" ] || cwd=$PWD
dir=$(printf '%s' "$cmd" | sed -nE 's/.*git -C ([^ ]+) (push|commit).*/\1/p')
[ -n "$dir" ] && cwd=$dir

root=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) || exit 0
[ -f "$root/package.json" ] || exit 0
script=$(jq -r '.scripts["format:check"] // empty' "$root/package.json" 2>/dev/null)
case "$script" in
  *oxfmt*) tool="npx --no-install oxfmt --check"; fix="npx oxfmt --write" ;;
  *prettier*) tool="npx --no-install prettier --check --ignore-unknown"; fix="npx prettier --write" ;;
  *) exit 0 ;;
esac
[ -n "${FORMAT_ADVISOR_TOOL:-}" ] && tool=$FORMAT_ADVISOR_TOOL

# The files that the commit or push can include: tracked changes in the work
# tree, and the commits that the upstream (or origin/HEAD) does not have yet.
base=$(git -C "$root" rev-parse -q --verify '@{u}' 2>/dev/null) \
  || base=$(git -C "$root" rev-parse -q --verify origin/HEAD 2>/dev/null) \
  || base=""
files=()
while IFS= read -r f; do
  [ -n "$f" ] && [ -f "$root/$f" ] && files+=("$f")
done < <({
  git -C "$root" diff --name-only HEAD 2>/dev/null
  [ -n "$base" ] && git -C "$root" diff --name-only "$base...HEAD" 2>/dev/null
} | sort -u)
[ "${#files[@]}" -gt 0 ] || exit 0

out=$(mktemp)
# exec: the subshell becomes the formatter, so the kill below stops the
# formatter and not only its parent shell.
# shellcheck disable=SC2086
(cd "$root" && exec $tool "${files[@]}" >"$out" 2>&1) &
pid=$!
for _ in $(seq 1 150); do
  kill -0 "$pid" 2>/dev/null || break
  sleep 0.1
done
if kill -0 "$pid" 2>/dev/null; then
  kill "$pid" 2>/dev/null
  rm -f "$out"
  exit 0
fi
wait "$pid" && { rm -f "$out"; exit 0; }

# Only the files that the formatter output names count: an error that names
# none of them (a missing formatter, a bad config) is not a layout problem.
report=$(sed -E 's/\x1b\[[0-9;]*m//g' "$out")
rm -f "$out"
failing=()
for f in "${files[@]}"; do
  printf '%s\n' "$report" | grep -Fq -- "$f" && failing+=("$f")
done
[ "${#failing[@]}" -gt 0 ] || exit 0

list=$(printf '%s ' "${failing[@]}")
list=${list% }
msg="format-check: the formatter reports layout problems in ${#failing[@]} file(s) that this $action can include: $list. The repo's \`format:check\` script ($script) fails on them in CI, and a linter does not catch this. From the repo root, run \`$fix $list\`, stage the files again, and commit the fix. This hook does not block the $action."
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $m}}'
exit 0
