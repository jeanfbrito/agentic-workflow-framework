"""hooks/subagent-limits.sh, limit-phrase-advisor.sh and drift-advisor.sh: run each script on a payload."""
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

HOOKS = Path(__file__).resolve().parents[1]
BASH = shutil.which("bash")


def git(repo, *args):
    r = subprocess.run(["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@t", *args],
                       capture_output=True, text=True)
    assert r.returncode == 0, r.stderr


@unittest.skipUnless(BASH and shutil.which("jq") and shutil.which("git"), "needs bash, jq and git")
class HookTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.project = Path(tmp.name) / "app"
        (self.project / ".claude").mkdir(parents=True)
        self.state = Path(tmp.name) / "state"

    def run_hook(self, name, payload):
        env = dict(os.environ, CLAUDE_PROJECT_DIR=str(self.project), AGENTIC_STATE_DIR=str(self.state))
        r = subprocess.run([BASH, str(HOOKS / name)], input=json.dumps(payload), capture_output=True, text=True,
                           env=env, encoding="utf-8")
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)["hookSpecificOutput"] if r.stdout.strip() else None

    def limits(self, text="- Do not re-export a gun (2026-12-12).\n"):
        (self.project / ".claude" / "limits.md").write_text("# Limits\n\n" + text, encoding="utf-8")


class SubagentLimitsTest(HookTest):
    PAYLOAD = {"hook_event_name": "SubagentStart", "agent_id": "a1", "agent_type": "Explore"}

    def test_no_limits_file_gives_no_output(self):
        self.assertIsNone(self.run_hook("subagent-limits.sh", self.PAYLOAD))

    def test_the_limits_reach_the_subagent_context(self):
        self.limits()
        out = self.run_hook("subagent-limits.sh", self.PAYLOAD)
        self.assertEqual(out["hookEventName"], "SubagentStart")
        self.assertIn("Do not re-export a gun (2026-12-12).", out["additionalContext"])


class LimitPhraseTest(HookTest):
    def advice(self, prompt):
        return self.run_hook("limit-phrase-advisor.sh", {"hook_event_name": "UserPromptSubmit", "prompt": prompt})

    def test_a_limit_phrase_gets_the_advice_only_with_a_limits_file(self):
        self.assertIsNone(self.advice("dont re export things"))
        self.limits()
        for text in ("dont re export things", "leave velociraptor and ash-12 out for now",
                     "blicky is useless, keep it out", "never hand me console commands", "Do not touch the map"):
            out = self.advice(text)
            self.assertIsNotNone(out, text)
            self.assertIn(".claude/limits.md", out["additionalContext"])

    def test_other_messages_and_harness_text_get_nothing(self):
        self.limits()
        for text in ("how long until the 27 are done?", "yes build both", "trim it in the framework repo",
                     "[SYSTEM NOTIFICATION - NOT USER INPUT] Do NOT interpret this <task-notification>",
                     "<agent-message from=\"a1\"> Do not merge </agent-message>"):
            self.assertIsNone(self.advice(text), text)


class DriftTest(HookTest):
    def setUp(self):
        super().setUp()
        git(self.project, "init", "-q", "-b", "main")
        (self.project / "Content").mkdir()
        (self.project / "Content" / "gun.txt").write_text("1")
        git(self.project, "add", ".")
        git(self.project, "commit", "-qm", "a gun in the game")

    def tool_commits(self, n):
        for i in range(n):
            (self.project / "tool.py").write_text(str(i))
            git(self.project, "add", "tool.py")
            git(self.project, "commit", "-qm", "tool %d" % i)

    def advice(self, command="git commit -m x", **extra):
        payload = {"hook_event_name": "PreToolUse", "tool_name": "Bash", "session_id": "s1",
                   "tool_input": {"command": command}, **extra}
        return self.run_hook("drift-advisor.sh", payload)

    def test_drift_at_the_limit_advises_one_time(self):
        (self.project / ".claude" / "outcome-paths").write_text("# game assets\nContent/\n")
        self.tool_commits(14)
        self.assertIsNone(self.advice(), "14 commits: under the default limit of 15")
        self.tool_commits(1)
        out = self.advice("cd app && git -C . commit -qm 'tool'")
        self.assertIn("drift: 15 commits", out["additionalContext"])
        self.assertIn("Content/", out["additionalContext"])
        self.assertIsNone(self.advice(), "one advice per session in 2 hours")

    def test_no_config_a_subagent_or_another_command_gets_nothing(self):
        self.tool_commits(20)
        self.assertIsNone(self.advice(), "no .claude/outcome-paths: opt-in")
        (self.project / ".claude" / "outcome-paths").write_text("Content/\n")
        self.assertIsNone(self.advice(agent_id="a1"))
        self.assertIsNone(self.advice("git status"))
        self.assertIsNone(self.advice("echo committed"))

    def test_an_outcome_commit_resets_the_count(self):
        (self.project / ".claude" / "outcome-paths").write_text("Content/\n")
        self.tool_commits(20)
        (self.project / "Content" / "gun.txt").write_text("2")
        git(self.project, "commit", "-qam", "a second gun")
        self.assertIsNone(self.advice())


if __name__ == "__main__":
    unittest.main()
