"""Run the hook scripts on real payloads, and check the doctrine that they point to."""
import json
import os
import re
import shutil
import subprocess
import tempfile
import time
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

    def run_hook(self, name, payload, cwd=None):
        env = dict(os.environ, CLAUDE_PROJECT_DIR=str(self.project), AGENTIC_STATE_DIR=str(self.state))
        r = subprocess.run([BASH, str(HOOKS / name)], input=json.dumps(payload), capture_output=True, text=True,
                           env=env, encoding="utf-8", cwd=cwd)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)["hookSpecificOutput"] if r.stdout.strip() else None

    def limits(self, text="- Do not re-export a gun (2026-12-12).\n", path="rules/limits.md"):
        file = self.project / ".claude" / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text("# Limits\n\n" + text, encoding="utf-8")


class SubagentLimitsTest(HookTest):
    PAYLOAD = {"hook_event_name": "SubagentStart", "agent_id": "a1", "agent_type": "Explore"}

    def test_no_limits_file_gives_no_output(self):
        self.assertIsNone(self.run_hook("subagent-limits.sh", self.PAYLOAD))

    def test_the_limits_reach_the_subagent_context(self):
        self.limits()
        out = self.run_hook("subagent-limits.sh", self.PAYLOAD)
        self.assertEqual(out["hookEventName"], "SubagentStart")
        self.assertIn("Do not re-export a gun (2026-12-12).", out["additionalContext"])
        self.assertIn("(.claude/rules/limits.md of the project)", out["additionalContext"])

    def test_the_old_path_still_works(self):
        self.limits(path="limits.md")
        out = self.run_hook("subagent-limits.sh", self.PAYLOAD)
        self.assertIn("(.claude/limits.md of the project)", out["additionalContext"])


class LimitPhraseTest(HookTest):
    def advice(self, prompt):
        return self.run_hook("limit-phrase-advisor.sh", {"hook_event_name": "UserPromptSubmit", "prompt": prompt})

    def test_a_limit_phrase_gets_the_advice_only_with_a_limits_file(self):
        self.assertIsNone(self.advice("dont re export things"))
        self.limits()
        for text in ("dont re export things", "leave velociraptor and ash-12 out for now",
                     "blicky is useless, keep it out", "never hand me console commands", "Do not touch the map",
                     "approved, just dont nudge the ticket", "yes commit but dont start the loop",
                     "dont mention the other product in PRs", "não mexe no mapa", "ok, mas nao publica ainda",
                     "deixa o menu de fora", "para de criar tickets", "nunca apaga os logs"):
            out = self.advice(text)
            self.assertIsNotNone(out, text)
            self.assertIn(".claude/rules/limits.md", out["additionalContext"])

    def test_other_messages_and_harness_text_get_nothing(self):
        self.limits()
        for text in ("how long until the 27 are done?", "yes build both", "trim it in the framework repo",
                     "we dont need w11 for now", "dont need to ask, do all needed", "e2e suite dont runs in the CI?",
                     "make the chip dont merge with the button", "I dont know if we need them there",
                     "nao precisa nota pra receber", "auto away nao fica sempre ligado?",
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
        payload = {"hook_event_name": "PostToolUse", "tool_name": "Bash", "session_id": "s1",
                   "cwd": str(self.project), "tool_input": {"command": command}, **extra}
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

    def test_the_count_is_for_the_checkout_that_got_the_commit(self):
        (self.project / ".claude" / "outcome-paths").write_text("Content/\n")  # not committed: only in the main checkout
        tree = self.project.parent / "tree"
        git(self.project, "worktree", "add", "-q", "-b", "tool", str(tree))
        at = tree.as_posix()  # a Bash command on Windows has C:/..., not a backslash path
        for i in range(15):
            git(tree, "commit", "-q", "--allow-empty", "-m", "tool %d" % i)
        self.assertIsNone(self.advice(), "the main checkout has no drift")
        for n, (command, cwd) in enumerate((("git commit -m x", tree), ("git -C %s commit -m x" % at, self.project),
                                            ("cd %s && git commit -m x" % at, self.project),
                                            ('cd "%s" && git commit -m x' % at, self.project))):
            out = self.advice(command, cwd=str(cwd), session_id="w%d" % n)
            self.assertIsNotNone(out, command)
            self.assertIn("drift: 15 commits", out["additionalContext"])


class TestRunTest(HookTest):
    def advice(self, ms, event="PostToolUse", command="yarn test"):
        return self.run_hook("test-run-advisor.sh", {"hook_event_name": event, "session_id": "s%s%s" % (ms, event),
                                                     "duration_ms": ms, "tool_input": {"command": command}})

    def test_only_a_slow_run_gets_advice_also_when_it_failed(self):
        self.assertIsNone(self.advice(59999))
        self.assertIsNone(self.advice(90000, command="ls"))
        for event in ("PostToolUse", "PostToolUseFailure"):
            out = self.advice(90000, event)
            self.assertEqual(out["hookEventName"], event)
            self.assertIn("took 90 s", out["additionalContext"])


class ContextTest(HookTest):
    def advice(self, tokens, command="git commit -m x", session="s1", **extra):
        def turn(n, **more):
            return json.dumps({"type": "assistant", "message": {"usage": {
                "input_tokens": 5, "cache_read_input_tokens": n - 5, "cache_creation_input_tokens": 0}}, **more})
        log = self.project / "t.jsonl"
        # A subagent turn and a line that is cut do not change the size of the main thread.
        log.write_text("\n".join([turn(1000), turn(tokens), turn(900000, isSidechain=True), '{"type": "assis']))
        return self.run_hook("context-advisor.sh", {
            "hook_event_name": "PostToolUse", "tool_name": "Bash", "session_id": session,
            "transcript_path": log.as_posix(), "tool_input": {"command": command}, **extra})

    def test_a_large_context_gets_one_advice_at_a_stop_point(self):
        self.assertIsNone(self.advice(199999))
        self.assertIsNone(self.advice(250000, command="git status"))
        self.assertIsNone(self.advice(250000, agent_id="a1"))
        self.assertIn("about 250K tokens", self.advice(250000)["additionalContext"])
        self.assertIsNone(self.advice(250000), "one advice per session in 2 hours")
        self.assertIsNotNone(self.advice(250000, "gh pr merge 12 --squash", "s2"))
        self.assertIsNotNone(self.advice(250000, "bash ~/.claude/hooks/ledger-append.sh done", "s3"))

    def test_no_transcript_gives_no_output(self):
        self.assertIsNone(self.advice(250000, transcript_path="/no/such/file"))

class RoleTest(HookTest):
    def advice(self, session="s1", agent_id=None, **tool_input):
        return self.run_hook("role-advisor.sh", {"hook_event_name": "PreToolUse", "tool_name": "Agent",
                                                 "session_id": session, "agent_id": agent_id, "tool_input": tool_input})

    def test_only_an_agent_with_no_role_and_no_model_gets_one_advice(self):
        self.assertIsNone(self.advice(subagent_type="finder"))
        self.assertIsNone(self.advice(subagent_type="general-purpose", model="haiku"))
        self.assertIsNone(self.advice(subagent_type="general-purpose", agent_id="a1"))
        self.assertIn("finder", self.advice(subagent_type="general-purpose")["additionalContext"])
        self.assertIsNone(self.advice(subagent_type="general-purpose"), "one advice per session")
        self.assertIsNotNone(self.advice(session="s2", prompt="x"), "no type is general-purpose")

    def test_each_role_in_the_advice_exists(self):
        text = self.advice(subagent_type="general-purpose")["additionalContext"]
        roles = {p.stem for p in (HOOKS.parent / "agents").glob("*.md")}
        named = set(re.findall(r"(\S+)(?: or (\S+))? \(", text.split("that fits: ")[1]))
        self.assertTrue(named)
        for role in {r for pair in named for r in pair if r}:
            self.assertIn(role, roles)

class SessionScanTest(HookTest):
    def test_old_handoffs_are_one_line(self):
        handoffs = self.project / ".localdev" / "workflow" / "handoffs"
        handoffs.mkdir(parents=True)
        for name, days in (("new", 1), ("old-a", 30), ("old-b", 161)):
            f = handoffs / (name + ".md")
            f.write_text("x")
            os.utime(f, (time.time() - days * 86400,) * 2)
        text = self.run_hook("session-scan.sh", {"source": "startup"}, cwd=self.project)["additionalContext"]
        self.assertIn("new.md", text)
        self.assertIn("2 handoff(s) older than 7 days", text)
        self.assertNotIn("old-", text)


class DoctrineTest(unittest.TestCase):
    TEXT = (HOOKS.parent / "AGENTIC.md").read_text(encoding="utf-8")

    def test_agentic_md_stays_small(self):
        # It loads in each session and each subagent. It was cut to 5.2 KB in 2026-09 and grew back to 16.7 KB.
        self.assertLessEqual(len(self.TEXT.encode()), 9000,
                             "move detail to skills/agentic-workflow/references/ or to a hook")

    def test_each_hook_points_to_a_section_that_exists(self):
        sections = re.findall(r"^## (.+)$", self.TEXT, re.M)
        for hook in HOOKS.glob("*.sh"):
            for ref in re.findall(r"AGENTIC\.md § ([^\n]*)", hook.read_text(encoding="utf-8")):
                self.assertTrue(any(ref.startswith(s) for s in sections), "%s: § %s" % (hook.name, ref[:40]))


if __name__ == "__main__":
    unittest.main()
