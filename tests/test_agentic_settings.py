"""Tests for scripts/agentic-settings.py: the settings.json entries of the framework."""
import importlib.util
import json
import os
import re
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("agentic_settings", ROOT / "scripts/agentic-settings.py")
settings = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(settings)

CLAUDE_DIR = settings.default_dir()


def group(*commands, matcher=""):
    return {"matcher": matcher, "hooks": [{"type": "command", "command": c} for c in commands]}


class SettingsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.tmp.name, "settings.json")

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, data):
        Path(self.path).write_text(json.dumps(data), encoding="utf-8")

    def read(self):
        return json.loads(Path(self.path).read_text(encoding="utf-8"))

    def commands(self, event):
        return [h["command"] for item in self.read().get("hooks", {}).get(event, []) for h in item["hooks"]]

    def test_other_tools_hooks_survive_install_and_uninstall(self):
        # The real loss: a name match on 'pre-compact.sh' and 'orchestrator.sh'
        # removed these two entries on every reinstall.
        foreign = ["bash ~/other-tool/hooks/pre-compact.sh", "bash ~/work/my-orchestrator.sh"]
        self.write({"hooks": {"PreCompact": [group(foreign[0])], "UserPromptSubmit": [group(foreign[1])]}})
        settings.install(self.path, CLAUDE_DIR)
        settings.install(self.path, CLAUDE_DIR)
        self.assertIn(foreign[0], self.commands("PreCompact"))
        self.assertIn(foreign[1], self.commands("UserPromptSubmit"))
        self.assertEqual(self.commands("PreCompact").count("bash ~/.claude/hooks/pre-compact.sh"), 1)
        settings.uninstall(self.path, CLAUDE_DIR)
        self.assertEqual(self.read()["hooks"], {"PreCompact": [group(foreign[0])],
                                                "UserPromptSubmit": [group(foreign[1])]})

    def test_a_shared_entry_keeps_the_other_hook(self):
        self.write({"hooks": {"Stop": [group("bash ~/.claude/hooks/stop-ledger-audit.sh", "bash ~/mine.sh")]}})
        settings.uninstall(self.path, CLAUDE_DIR)
        self.assertEqual(self.commands("Stop"), ["bash ~/mine.sh"])

    def test_a_command_that_chains_our_hook_with_another_stays(self):
        # The user wrote this command. A removal also loses notify-done.sh.
        chained = "bash ~/.claude/hooks/stop-ledger-audit.sh; bash ~/bin/notify-done.sh"
        self.write({"hooks": {"Stop": [group(chained)]}})
        settings.install(self.path, CLAUDE_DIR)
        self.assertIn(chained, self.commands("Stop"))
        settings.uninstall(self.path, CLAUDE_DIR)
        self.assertEqual(self.commands("Stop"), [chained])

    def test_install_replaces_old_command_forms(self):
        old_leak = "python3 ~/.claude/skills/harness-leak-review/scripts/harness_leaks.py --hook"
        self.write({"hooks": {
            "SessionStart": [group("echo 'agentic: armed'"), group("$HOME/.claude/hooks/session-scan.sh")],
            "PreToolUse": [group(old_leak, matcher="Edit|Write|MultiEdit|Bash")]}})
        settings.install(self.path, CLAUDE_DIR)
        self.assertEqual(self.commands("SessionStart"), ["bash ~/.claude/hooks/session-scan.sh",
                                                         "bash ~/.claude/hooks/skill-review-nudge.sh"])
        self.assertNotIn(old_leak, self.commands("PreToolUse"))
        self.assertEqual(settings.missing(self.read(), CLAUDE_DIR), [])

    def test_install_then_uninstall_leaves_no_entry(self):
        self.write({"model": "opus", "permissions": {"allow": ["Bash(ls:*)", "Write(docs/KNOWN_ISSUES.md)",
                                                                "Edit(.claude/mytasks/**)"]}})
        settings.install(self.path, CLAUDE_DIR)
        allow = self.read()["permissions"]["allow"]
        self.assertEqual(allow, ["Bash(ls:*)"] + settings.GLOBS)
        settings.uninstall(self.path, CLAUDE_DIR)
        self.assertEqual(self.read(), {"model": "opus", "permissions": {"allow": ["Bash(ls:*)"]}})

    def test_custom_config_dir_gets_absolute_commands(self):
        custom = os.path.join(self.tmp.name, "my config")
        settings.install(self.path, custom)
        self.assertEqual(self.commands("Stop"), [f"bash '{settings.slashes(custom)}/hooks/{name}'"
                                                 for name in ("stop-ledger-audit.sh", "stall-advisor.sh")])
        self.assertEqual(settings.missing(self.read(), custom), [])
        settings.uninstall(self.path, custom)
        self.assertNotIn("hooks", self.read())

    def test_invalid_settings_file_is_rejected_and_kept(self):
        Path(self.path).write_text('{"hooks": ', encoding="utf-8")
        self.assertEqual(settings.main(["x", "check", self.path]), 1)
        with self.assertRaises(settings.Invalid):
            settings.install(self.path, CLAUDE_DIR)
        self.assertEqual(Path(self.path).read_text(encoding="utf-8"), '{"hooks": ')

    @unittest.skipIf(os.name == "nt", "symlinks need Developer Mode on Windows")
    def test_a_symlinked_settings_file_stays_a_symlink(self):
        real = os.path.join(self.tmp.name, "dotfiles-settings.json")
        Path(real).write_text('{"note": "é"}', encoding="utf-8")
        os.symlink(real, self.path)
        settings.install(self.path, CLAUDE_DIR)
        self.assertTrue(os.path.islink(self.path))
        self.assertIn('"note": "é"', Path(real).read_text(encoding="utf-8"))

    def test_install_warns_only_when_the_plugin_is_installed_and_enabled(self):
        key = "agentic-workflow-framework@agentic-workflow-framework"
        registry = Path(self.tmp.name) / "plugins" / "installed_plugins.json"

        def warned(enabled_plugins):
            self.write({"enabledPlugins": enabled_plugins} if enabled_plugins is not None else {})
            return "WARNING" in settings.install(self.path, CLAUDE_DIR)

        self.assertFalse(warned(None), "no plugin registry")
        registry.parent.mkdir()
        registry.write_text(json.dumps({"version": 2, "plugins": {"other@market": []}}), encoding="utf-8")
        self.assertFalse(warned({key: True}), "the plugin is not in the registry")
        registry.write_text(json.dumps({"version": 2, "plugins": {key: [{"scope": "user"}]}}), encoding="utf-8")
        self.assertTrue(warned({key: True}))
        self.assertTrue(warned(None), "installed with no setting counts as enabled")
        self.assertFalse(warned({key: False}), "installed and disabled runs no hook")
        self.assertEqual(json.loads(Path(self.path).read_text(encoding="utf-8"))["enabledPlugins"], {key: False})

    def test_a_missing_role_plugin_gives_its_install_command(self):
        lines = settings.missing_tools(self.path)
        self.assertEqual(len(lines), 2)
        self.assertIn("claude plugin install context7@claude-plugins-official", lines[0])
        registry = Path(self.tmp.name) / "plugins" / "installed_plugins.json"
        registry.parent.mkdir()
        registry.write_text(json.dumps({"version": 2, "plugins": {"context7@other-market": []}}), encoding="utf-8")
        self.assertEqual(settings.missing_tools(self.path), lines[1:], "each marketplace counts")

    def test_role_plugins_are_the_plugins_that_the_roles_name(self):
        text = "".join(p.read_text(encoding="utf-8") for p in (ROOT / "agents").glob("*.md"))
        self.assertEqual({name for name, *_ in settings.ROLE_PLUGINS}, set(re.findall(r"mcp__plugin_([^_]+)_", text)))

    def test_plugin_manifest_runs_every_hook(self):
        self.assertEqual(settings.plugin(str(ROOT)), [])


if __name__ == "__main__":
    unittest.main()
