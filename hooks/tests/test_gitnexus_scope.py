"""hooks/gitnexus-scope.cjs: which repo a GitNexus call with no repo reads."""
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

HOOK = Path(__file__).resolve().parents[1] / "gitnexus-scope.cjs"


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
        self.agent.symlink_to("/bin/sh")

    def hook(self, cwd, tool="query", marks="", **tool_input):
        """Run the hook under the stand-in agent. `marks` is shell code that runs first, with $$ = the agent pid."""
        payload = json.dumps({"tool_name": f"mcp__gitnexus__{tool}", "tool_input": tool_input, "cwd": str(cwd)})
        r = subprocess.run([str(self.agent), "-c", f"{marks} node {HOOK}"], input=payload, capture_output=True,
                           text=True, env={**os.environ, "GITNEXUS_SCOPE_DIR": str(self.scope)})
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)["hookSpecificOutput"] if r.stdout else {}

    def mark(self, *checkouts, live=True):
        """Shell code that writes one scope mark per checkout, each with its own lock file."""
        code, marks = "", {}
        for i, checkout in enumerate(checkouts):
            lock = self.base / f"lock{i}"
            if live:
                code += f"echo '{{\"agent_pid\": '$$'}}' > {lock}; "
            marks[str(lock)] = str(checkout)
        return code + f"echo '{json.dumps(marks)}' > {self.scope}/$$.json;"

    def test_a_worktree_with_no_index_of_its_own_reads_the_main_checkout(self):
        out = self.hook(self.tree, tool="detect_changes")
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

    def test_a_repo_in_the_call_is_never_replaced(self):
        (self.tree / ".gitnexus").mkdir()
        out = self.hook(self.base, marks=self.mark(self.tree), repo="other")
        self.assertEqual(out, {})


if __name__ == "__main__":
    unittest.main()
