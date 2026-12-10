"""hooks/gitnexus-scope.cjs: which repo a GitNexus call with no repo reads."""
import json
import os
import shlex
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

HOOK = Path(__file__).resolve().parents[1] / "gitnexus-scope.cjs"
WINDOWS = os.name == "nt"
# The agent pid in the shell code. Windows has no `ps -o`, so the hook reads CLAUDE_PID there.
AGENT_PID = '"$CLAUDE_PID"' if WINDOWS else "$$"


def q(path):
    """A path for sh code. It is unchanged on POSIX; sh would drop the backslashes of a Windows path."""
    return shlex.quote(str(path))


def git(repo, *args):
    r = subprocess.run(["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@t", *args],
                       capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    return r.stdout


class ScopeTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(os.path.realpath(tmp.name))
        self.main = self.base / "app"
        self.main.mkdir()
        (self.main / "a.txt").write_text("a\n")
        git(self.main, "init", "-q", "-b", "main")
        git(self.main, "add", ".")
        git(self.main, "commit", "-qm", "start")
        (self.main / ".gitnexus").mkdir()
        self.tree = self.base / "app-wt"
        git(self.main, "worktree", "add", "-q", "-b", "loop", str(self.tree))
        self.scope = self.base / "scope"
        self.scope.mkdir()
        self.agent = self.base / "claude"  # a shell named like the agent: the hook finds the session by that name
        self.config = self.base / "config"  # an empty Claude config folder: no allow rules of the real user
        self.config.mkdir()
        env = {"GITNEXUS_SCOPE_DIR": str(self.scope), "CLAUDE_CONFIG_DIR": str(self.config)}
        if WINDOWS:  # Git's sh runs the code, and this test process is the agent
            self.agent = shutil.which("sh")
            if not self.agent:
                self.skipTest("needs the sh of Git for Windows on PATH")
            env["CLAUDE_PID"] = str(os.getpid())
        else:
            self.agent.symlink_to("/bin/sh")
        self.env = {**os.environ, **env}

    def hook(self, cwd, tool="query", marks="", mode="default", **tool_input):
        """Run the hook under the stand-in agent. `marks` is shell code that runs first, with AGENT_PID = the agent pid."""
        payload = json.dumps({"tool_name": f"mcp__gitnexus__{tool}", "tool_input": tool_input, "cwd": str(cwd),
                              "permission_mode": mode})
        r = subprocess.run([str(self.agent), "-c", f"{marks} node {q(HOOK)}"], input=payload, capture_output=True,
                           text=True, env=self.env)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)["hookSpecificOutput"] if r.stdout else {}

    def mark(self, *checkouts, live=True):
        """Shell code that writes one scope mark per checkout, each with its own lock file."""
        code, marks = "", {}
        for i, checkout in enumerate(checkouts):
            lock = self.base / f"lock{i}"
            if live:
                code += f"echo '{{\"agent_pid\": '{AGENT_PID}'}}' > {q(lock)}; "
            marks[str(lock)] = str(checkout)
        # The JSON goes in the environment: on Windows, the command line of sh turns each \\ of the JSON into \.
        self.env = {**self.env, "SCOPE_MARKS": json.dumps(marks)}
        return code + f"printf '%s\\n' \"$SCOPE_MARKS\" > {q(self.scope)}/{AGENT_PID}.json;"

    def test_a_worktree_with_no_index_of_its_own_reads_the_main_checkout(self):
        out = self.hook(self.tree, tool="detect_changes")
        self.assertEqual(out["updatedInput"], {"repo": str(self.main), "worktree": str(self.tree)})

    def test_a_repo_given_as_the_main_checkout_path_still_gets_the_worktree(self):
        # Git prints C:/x on Windows; the hook must compare native paths, or it never fills the worktree.
        out = self.hook(self.tree, tool="detect_changes", repo=str(self.main))
        self.assertEqual(out["updatedInput"], {"repo": str(self.main), "worktree": str(self.tree)})

    def test_a_worktree_with_its_own_index_reads_that_index(self):
        (self.tree / ".gitnexus").mkdir()
        out = self.hook(self.tree, tool="detect_changes")
        self.assertEqual(out["updatedInput"], {"repo": str(self.tree), "worktree": str(self.tree)})

    def test_the_cycle_of_this_session_decides_the_repo(self):
        (self.tree / ".gitnexus").mkdir()
        out = self.hook(self.base, marks=self.mark(self.tree))  # the session runs in a folder outside the repo
        self.assertEqual(out["updatedInput"], {"repo": str(self.tree)})

    def test_a_mark_whose_lock_is_gone_counts_for_nothing(self):
        (self.tree / ".gitnexus").mkdir()
        out = self.hook(self.main, marks=self.mark(self.tree, live=False))
        self.assertEqual(out["updatedInput"], {"repo": str(self.main)})

    def test_two_cycles_of_one_session_fill_no_repo(self):
        other = self.base / "app-wt2"
        git(self.main, "worktree", "add", "-q", "-b", "loop2", str(other))
        for tree in (self.tree, other):
            (tree / ".gitnexus").mkdir()
        out = self.hook(self.main, marks=self.mark(self.tree, other))
        self.assertNotIn("updatedInput", out)
        self.assertIn("Pass repo", out["additionalContext"])

    def test_auto_mode_leaves_a_call_unchanged_when_no_allow_rule_covers_the_tool(self):
        # Measured on Claude Code 2.1.341: auto mode denied route_map with a filled repo and ran query, which a rule allows.
        out = self.hook(self.tree, tool="route_map", mode="auto")
        self.assertNotIn("updatedInput", out)
        self.assertIn(f"repo={self.main}", out["additionalContext"])

    def test_auto_mode_fills_a_tool_that_an_allow_rule_covers(self):
        (self.config / "settings.json").write_text(json.dumps({"permissions": {"allow": ["mcp__gitnexus__query"]}}))
        self.assertEqual(self.hook(self.tree, mode="auto")["updatedInput"], {"repo": str(self.main)})
        self.assertNotIn("updatedInput", self.hook(self.tree, tool="cypher", mode="auto"))
        (self.config / "settings.json").write_text(json.dumps({"permissions": {"allow": ["mcp__gitnexus__*"]}}))
        self.assertEqual(self.hook(self.tree, tool="cypher", mode="auto")["updatedInput"], {"repo": str(self.main)})

    def test_a_repo_in_the_call_is_never_replaced(self):
        (self.tree / ".gitnexus").mkdir()
        out = self.hook(self.base, marks=self.mark(self.tree), repo="other")
        self.assertEqual(out, {})


if __name__ == "__main__":
    unittest.main()
