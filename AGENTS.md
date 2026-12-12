# Agent guidance for this repository

This file holds only what the code does not show. Read `lessons.md` before you
change `install.sh`, the hooks or the agent files: it records the faults that
earlier changes caused.

## Git hooks

Turn the hooks on once per clone:

```bash
git config core.hooksPath .githooks
```

- **`commit-msg`**: commit messages here are public, so they follow Simplified
  Technical English (see `AGENTIC.md` § Writing). The hook runs the
  `asd-ste100` linter and rejects a message with a hard finding. Without the
  linter, it warns and allows the commit. If a finding must stay, such as
  verbatim product text, commit with `--no-verify` and say why in the body.
- **`pre-commit`**: when a shell script is staged, the hook runs shellcheck on
  every tracked script and stops the commit on a finding. The CI job runs
  `bash .githooks/pre-commit --all`, so the file list and the flags are in
  that one file.
- **`pre-push`**: the hook runs the unit tests and the install, verify and
  uninstall smoke tests on a clean clone of each pushed commit. A failure stops
  the push. It takes about 1 minute, and a commit that passed is not
  checked again. CI is still the only check on Windows and Linux, so push a
  branch before you move `main`. The hook also gives a note when plugin files
  changed after the version in `.claude-plugin/plugin.json` was set. Claude
  Code installs a new plugin version only when that version changes. That note
  does not stop the push.
