"""Regression tests for skills/skill-review/scripts/skill_review.py."""
import importlib.util
import json
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from unittest import mock
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "skills/skill-review/scripts/skill_review.py"
SPEC = importlib.util.spec_from_file_location("skill_review", SCRIPT)
skill_review = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(skill_review)

# Larger than the 16 MiB cap that issue #3 reported, so the old code cut it.
FILLER_BYTES = 17 * 1024 * 1024


def line(ts, content, kind="assistant"):
    return json.dumps({"type": kind, "timestamp": ts.isoformat(), "cwd": "/repo",
                       "message": {"role": kind, "content": content}}) + "\n"


def skill_call(ts, name):
    return line(ts, [{"type": "tool_use", "name": "Skill", "input": {"skill": name}}])


def write_transcript(path, filler_ts, tail):
    """Write filler text lines past the old cap, then the tail lines."""
    filler = line(filler_ts, "x" * 4000, kind="user")
    with path.open("w") as fh:
        for _ in range(FILLER_BYTES // len(filler) + 1):
            fh.write(filler)
        fh.writelines(tail)


class NudgeTest(unittest.TestCase):
    def test_a_stale_report_starts_one_measure_per_day(self):
        # A measure that failed wrote no state, so each new session started it again.
        with tempfile.TemporaryDirectory() as tmp, \
                mock.patch.object(skill_review, "STATE_DIR", Path(tmp)), \
                mock.patch.object(skill_review, "load_config", return_value={"wiki_dir": tmp}), \
                mock.patch.object(skill_review.subprocess, "Popen") as popen:
            skill_review.cmd_nudge(None)
            skill_review.cmd_nudge(None)
        self.assertEqual(popen.call_count, 1)


class WorktreeTest(unittest.TestCase):
    def test_a_linked_worktree_is_not_a_project_of_its_own(self):
        with tempfile.TemporaryDirectory() as tmp:
            main, tree = Path(tmp) / "app", Path(tmp) / "agent-a1"
            (main / ".git" / "worktrees" / "agent-a1").mkdir(parents=True)
            for root in (main, tree):
                (root / ".claude/skills/ship").mkdir(parents=True)
                (root / ".claude/skills/ship/SKILL.md").write_text("---\nname: ship\ndescription: x\n---\n")
            (tree / ".git").write_text("gitdir: %s\n" % (main / ".git" / "worktrees" / "agent-a1"))
            skills = skill_review.project_skills({main, tree})
        self.assertEqual(list(skills), ["app/ship"])
        self.assertEqual(skills["app/ship"]["path"], str(main / ".claude/skills/ship"))


class ScanSessionTailTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        self.now = datetime.now(timezone.utc)
        self.since = self.now - timedelta(days=7)

    def tearDown(self):
        self.tmp.cleanup()

    def scan(self, path):
        return skill_review.scan_session(path, self.since, None, [])

    def test_skips_a_line_that_is_json_but_not_an_object(self):
        path = self.dir / "odd.jsonl"
        path.write_text('[]\n"text"\n' + skill_call(self.now, "jira"))
        self.assertEqual([name for name, _ in self.scan(path)["invocations"]], ["jira"])

    def test_counts_skill_use_after_old_cap(self):
        path = self.dir / "long.jsonl"
        write_transcript(path, self.now - timedelta(days=1),
                         [skill_call(self.now - timedelta(hours=1), "commit")])
        facts = self.scan(path)
        self.assertIsNotNone(facts)
        self.assertEqual([name for name, _ in facts["invocations"]], ["commit"])

    def test_keeps_resumed_session_whose_start_predates_window(self):
        path = self.dir / "resumed.jsonl"
        write_transcript(path, self.now - timedelta(days=30),
                         [skill_call(self.now - timedelta(hours=1), "babysit")])
        facts = self.scan(path)
        self.assertIsNotNone(facts, "session with in-window activity was skipped")
        self.assertEqual([name for name, _ in facts["invocations"]], ["babysit"])
        self.assertGreaterEqual(facts["last_ts"], self.since)


if __name__ == "__main__":
    unittest.main()
