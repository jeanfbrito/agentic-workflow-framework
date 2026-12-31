"""Run install.sh with tools that do not start, and check the MISSING lines."""
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASH = shutil.which("bash")


@unittest.skipUnless(BASH and shutil.which("git"), "needs bash and git")
class InstallToolsTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home, self.bin, self.repo = (Path(tmp.name) / d for d in ("home", "bin", "repo"))
        self.home.mkdir()
        self.bin.mkdir()
        shutil.copytree(ROOT, self.repo, ignore=shutil.ignore_patterns(".*", "__pycache__", "tests"))
        # The full verify.sh has its own CI step and takes 13 s.
        (self.repo / "verify.sh").write_text("exit 0\n", encoding="utf-8")

    def install(self, *broken):
        for name in broken:
            (self.bin / name).write_text("#!/bin/sh\nexit 1\n", encoding="utf-8", newline="\n")
            (self.bin / name).chmod(0o755)
        env = dict(os.environ, HOME=self.home.as_posix(), PATH=f"{self.bin}{os.pathsep}{os.environ['PATH']}")
        env.pop("CLAUDE_CONFIG_DIR", None)
        return subprocess.run([BASH, (self.repo / "install.sh").as_posix(), "--yes", "--copy"], capture_output=True,
                              text=True, encoding="utf-8", env=env, stdin=subprocess.DEVNULL)

    def test_a_missing_required_tool_stops_before_any_change_and_names_every_tool(self):
        r = self.install("git", "jq")
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertRegex(r.stderr, r"MISSING git: .*install")
        self.assertRegex(r.stderr, r"MISSING jq, .*: .*install")
        self.assertEqual(list(self.home.iterdir()), [])

    def test_a_missing_optional_tool_installs_and_names_the_command(self):
        r = self.install("jq")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertTrue((self.home / ".claude" / "AGENTIC.md").is_file())
        self.assertNotIn("MISSING git", r.stdout + r.stderr)
        for line in (r"MISSING jq, .*: .*install", "MISSING context7 plugin, .*: claude plugin", "MISSING context-mode plugin"):
            self.assertRegex(r.stdout, line)


if __name__ == "__main__":
    unittest.main()
