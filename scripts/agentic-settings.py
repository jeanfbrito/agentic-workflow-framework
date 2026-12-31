#!/usr/bin/env python3
"""Add, remove and check this framework's entries in Claude Code's settings.json.

  agentic-settings.py check     <settings.json>               exit 1 when the file cannot be patched
  agentic-settings.py install   <settings.json> <claude-dir>  set the hook entries and permission globs
  agentic-settings.py uninstall <settings.json> <claude-dir>  remove them
  agentic-settings.py status    <settings.json> <claude-dir>  exit 1 when an entry or a glob is missing
  agentic-settings.py plugin    <repo-root>                   exit 1 when plugin.json does not run every hook
  agentic-settings.py tools     <settings.json>               print the plugins that roles use and that are missing

HOOKS is the one list of hook entries. install.sh, uninstall.sh and verify.sh
call this file, and `plugin` compares the list with .claude-plugin/plugin.json,
so a new hook needs one row here and one entry there.

An entry belongs to this framework only when its command names a hook file in
the Claude config folder (`~/.claude/hooks/<file>`). A match on the file name
alone also removed the hooks of other tools (`bash ~/other-tool/pre-compact.sh`).
"""
import json
import os
import shlex
import shutil
import sys

# (event, matcher, file in <claude-dir>/hooks, timeout in seconds or None)
HOOKS = [
    ("SessionStart", "", "session-scan.sh", None),
    ("SessionStart", "startup|resume", "skill-review-nudge.sh", 10),
    ("PreCompact", "", "pre-compact.sh", None),
    ("Stop", "", "stop-ledger-audit.sh", None),
    ("Stop", "", "stall-advisor.sh", 5),
    ("UserPromptSubmit", "", "limit-phrase-advisor.sh", 5),
    ("SubagentStart", "", "subagent-limits.sh", 5),
    ("PostToolUse", "Bash", "test-run-advisor.sh", 5),
    ("PostToolUseFailure", "Bash", "test-run-advisor.sh", 5),
    ("PostToolUse", "Bash", "poll-advisor.sh", 5),
    ("PostToolUseFailure", "Bash", "poll-advisor.sh", 5),
    ("PreToolUse", "Bash|PowerShell", "windows-shell-guard.sh", 5),
    ("PreToolUse", "Bash", "format-check-advisor.sh", 20),
    ("PostToolUse", "Bash", "context-advisor.sh", 5),
    ("PreToolUse", "Agent|Task", "role-advisor.sh", 5),
    ("PreToolUse", "Edit|Write|MultiEdit|Bash", "harness-leak-advisor.sh", 5),
    ("PostToolUseFailure", "Bash", "struggle-advisor.sh", 5),
]
# Commands that older installs registered. They are removed, never added.
PLUGIN = "agentic-workflow-framework"
# (plugin that roles in agents/ name in `tools:`, its marketplace, the repository of that marketplace, its use)
ROLE_PLUGINS = [
    ("context7", "claude-plugins-official", "anthropics/claude-plugins-official", "five roles read current docs with it"),
    ("context-mode", "context-mode", "mksglu/context-mode", "the researcher reads long pages with it"),
]
LEGACY_PATHS = ["hooks/push-run-advisor.sh", "hooks/orchestrator.sh", "hooks/gitnexus-scope.cjs",
                "hooks/drift-advisor.sh",
                "skills/harness-leak-review/scripts/harness_leaks.py",
                "hooks/msys-guard.py", "hooks/stdin-python-guard.py"]  # the last two: now windows-shell-guard.sh
LEGACY_TEXT = ["agentic: armed"]  # the inline SessionStart digest from before session-scan.sh

GLOBS = [
    "Edit(.localdev/workflow/**)",
    "Edit(.localdev/workflow/handoffs/**)",
    "Edit(docs/KNOWN_ISSUES.md)",
]
# Claude Code matches file permissions only against Edit(path) rules and warns
# at startup about each Write(path) rule, so the Write globs of older installs go.
LEGACY_GLOBS = [g.replace("Edit(", "Write(", 1) for g in GLOBS]
LEGACY_GLOB_TEXT = ".claude/mytasks"  # the ledger path before .localdev/workflow


class Invalid(ValueError):
    pass


def slashes(path):
    return path.replace("\\", "/").rstrip("/")


def default_dir():
    return slashes(os.path.expanduser("~/.claude"))


def command(claude_dir, name):
    """The command string of one hook. The default config folder stays
    `~/.claude/hooks`, so settings.json is the same on every machine."""
    if os.path.normcase(os.path.realpath(claude_dir)) == os.path.normcase(os.path.realpath(default_dir())):
        return f"bash ~/.claude/hooks/{name}"
    return f"bash {shlex.quote(slashes(claude_dir) + '/hooks/' + name)}"


def entry(claude_dir, matcher, name, timeout):
    hook = {"type": "command", "command": command(claude_dir, name)}
    if timeout:
        hook["timeout"] = timeout
    return {"matcher": matcher, "hooks": [hook]}


def is_ours(cmd, claude_dir):
    if not isinstance(cmd, str):
        return False
    if any(text in cmd for text in LEGACY_TEXT):
        return True
    if cmd in {command(claude_dir, name) for _, _, name, _ in HOOKS}:
        return True
    # A command that chains a framework hook with another command is the
    # user's own: a removal also loses the other command.
    if any(c in cmd for c in ";&|\n"):
        return False
    cmd = cmd.replace("\\", "/")
    dirs = {"~/.claude", "$HOME/.claude", "${HOME}/.claude", default_dir(), slashes(claude_dir)}
    paths = ["hooks/" + name for _, _, name, _ in HOOKS] + LEGACY_PATHS
    return any(f"{d}/{p}" in cmd for d in dirs for p in paths)


def strip(entries, claude_dir):
    """Remove this framework's hooks. An entry that also holds another hook
    keeps that hook. Returns (kept entries, number of hooks removed)."""
    kept, removed = [], 0
    for item in entries:
        inner = item.get("hooks") if isinstance(item, dict) else None
        if not isinstance(inner, list):
            kept.append(item)
            continue
        rest = [h for h in inner if not (isinstance(h, dict) and is_ours(h.get("command"), claude_dir))]
        removed += len(inner) - len(rest)
        if len(rest) == len(inner):
            kept.append(item)
        elif rest:
            kept.append({**item, "hooks": rest})
    return kept, removed


def load(path):
    """Return the settings object. A missing or empty file is {}."""
    if not os.path.isfile(path) or os.path.getsize(path) == 0:
        return {}
    try:
        with open(path, encoding="utf-8-sig") as fh:  # -sig: Windows Notepad adds a BOM
            data = json.load(fh)
    except ValueError as error:
        raise Invalid(f"{path} is not valid JSON ({error}). Fix it and run again.")
    hooks = data.get("hooks", {}) if isinstance(data, dict) else None
    if not isinstance(hooks, dict) or not all(isinstance(v, list) for v in hooks.values()):
        raise Invalid(f"{path}: expected an object with a `hooks` object of lists.")
    perms = data.get("permissions", {})
    if not isinstance(perms, dict) or not isinstance(perms.get("allow", []), list):
        raise Invalid(f"{path}: expected `permissions.allow` to be a list.")
    return data


def save(path, data):
    """Write through a temporary file, so a failed write cannot leave half a
    settings.json. A symlinked settings.json stays a symlink."""
    real = os.path.realpath(path)
    tmp = real + ".agentic-tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(data, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    if os.path.exists(real):
        shutil.copymode(real, tmp)
    try:
        os.replace(tmp, real)
    except OSError:
        # Windows refuses the replace while another program has the file open.
        shutil.copyfile(tmp, real)
        os.remove(tmp)


def missing(data, claude_dir):
    """The hook files and permission globs that settings.json does not have.
    A hook counts when its command is under its event and matcher, also when
    the user moved it into an entry that holds other hooks."""
    out = []
    for event, matcher, name, _ in HOOKS:
        cmd = command(claude_dir, name)
        entries = [e for e in data.get("hooks", {}).get(event, []) if isinstance(e, dict)]
        if not any(e.get("matcher", "") == matcher and isinstance(h, dict) and h.get("command") == cmd
                   for e in entries for h in e.get("hooks") or []):
            out.append(f"hooks.{event}: {name}")
    allow = data.get("permissions", {}).get("allow", [])
    return out + [g for g in GLOBS if g not in allow]


def installed_plugins(path):
    """The `name@marketplace` keys of the installed plugins, also of the disabled ones."""
    try:
        with open(os.path.join(os.path.dirname(path), "plugins", "installed_plugins.json"), encoding="utf-8") as fh:
            registry = json.load(fh)
        return list(registry.get("plugins", registry))
    except (OSError, ValueError, AttributeError):
        return []


def missing_tools(path):
    """One line for each role plugin that is not installed. A disabled plugin is the user's choice."""
    have = {key.split("@")[0] for key in installed_plugins(path)}
    return [f"  MISSING {name} plugin, {use}: claude plugin marketplace add {repo} && claude plugin install {name}@{market}"
            for name, market, repo, use in ROLE_PLUGINS if name not in have]


def plugin_warning(path, data):
    """The plugin runs the same hooks from its own folder, so with the two
    installs each hook runs two times. A plugin that is installed and disabled
    runs no hook: that is the setup to test the plugin from a clone."""
    keys = [k for k in installed_plugins(path) if k.startswith(PLUGIN + "@")]
    enabled = data.get("enabledPlugins")
    if not keys or all(isinstance(enabled, dict) and enabled.get(k) is False for k in keys):
        return []
    return ["", f"WARNING: the {PLUGIN} plugin is installed too, so each hook runs two times.",
            "  Keep one install path: disable or remove the plugin with /plugin, or run ./uninstall.sh."]


def install(path, claude_dir):
    data = load(path)
    hooks = data.setdefault("hooks", {})
    for event in list(hooks):
        hooks[event], n = strip(hooks[event], claude_dir)
        if n and not hooks[event]:
            del hooks[event]
    for event, matcher, name, timeout in HOOKS:
        hooks.setdefault(event, []).append(entry(claude_dir, matcher, name, timeout))
    perms = data.setdefault("permissions", {})
    allow = [g for g in perms.get("allow", [])
             if not (isinstance(g, str) and (g in LEGACY_GLOBS or LEGACY_GLOB_TEXT in g))]
    perms["allow"] = allow + [g for g in GLOBS if g not in allow]
    save(path, data)
    lines = ["settings.json hook entries:"]
    lines += [f"  hooks.{event:<19} {name}" for event, _, name, _ in HOOKS]
    lines += ["", "settings.json permissions.allow:"] + [f"  {g}" for g in GLOBS]
    return "\n".join(lines + plugin_warning(path, data))


def uninstall(path, claude_dir):
    data = load(path)
    if not data:
        return "settings.json not found or empty -- nothing to do"
    hooks, removed = data.get("hooks", {}), 0
    for event in list(hooks):
        hooks[event], n = strip(hooks[event], claude_dir)
        removed += n
        if n and not hooks[event]:
            del hooks[event]
    if removed and not hooks:
        del data["hooks"]
    allow = data.get("permissions", {}).get("allow", [])
    ours = set(GLOBS + LEGACY_GLOBS)
    rest = [g for g in allow if not (isinstance(g, str) and (g in ours or LEGACY_GLOB_TEXT in g))]
    if len(rest) != len(allow):
        data["permissions"]["allow"] = rest
    if removed or len(rest) != len(allow):
        save(path, data)
    return f"removed {removed} hook entries and {len(allow) - len(rest)} permission globs"


def plugin(root):
    """Every hook in HOOKS must also run from plugin.json, and plugin.json
    must name only hook files that exist."""
    with open(os.path.join(root, ".claude-plugin", "plugin.json"), encoding="utf-8") as fh:
        manifest = json.load(fh)
    commands = [h.get("command", "") for entries in manifest.get("hooks", {}).values()
                for item in entries for h in item.get("hooks", [])]
    problems = [f"plugin.json does not run hooks/{name}" for _, _, name, _ in HOOKS
                if not any(f"/hooks/{name}" in c for c in commands)]
    for cmd in commands:
        name = (cmd.split("/hooks/", 1)[1].split('"', 1)[0].split() or [""])[0] if "/hooks/" in cmd else ""
        if not name or not os.path.isfile(os.path.join(root, "hooks", name)):
            problems.append(f"plugin.json runs a hook file that does not exist: {cmd}")
    return problems


def main(argv):
    mode, args = (argv[1] if len(argv) > 1 else ""), argv[2:]
    try:
        if mode == "check" and len(args) == 1:
            load(args[0])
        elif mode == "install" and len(args) == 2:
            print(install(*args))
        elif mode == "uninstall" and len(args) == 2:
            print(uninstall(*args))
        elif mode == "status" and len(args) == 2:
            gaps = missing(load(args[0]), args[1])
            if gaps:
                print("missing in settings.json: " + ", ".join(gaps), file=sys.stderr)
                return 1
        elif mode == "tools" and len(args) == 1:
            print("\n".join(missing_tools(args[0])))
        elif mode == "plugin" and len(args) == 1:
            problems = plugin(args[0])
            if problems:
                print("\n".join(problems), file=sys.stderr)
                return 1
        else:
            print(__doc__, file=sys.stderr)
            return 2
    except Invalid as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
