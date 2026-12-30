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


class HookFaultTest(unittest.TestCase):
    """In one project, 655 calls had a hook timeout in 31 days, and nothing showed it."""

    def test_the_nudge_names_the_hooks_that_did_not_run(self):
        now = datetime.now(timezone.utc)
        records = [
            {"type": "hook_cancelled", "timedOut": True},
            {"type": "hook_cancelled", "timedOut": False},  # the user stopped the turn
            {"type": "hook_non_blocking_error", "exitCode": 126},
            {"type": "hook_non_blocking_error", "exitCode": 1},  # it ran, and it failed
        ]
        old = {"type": "hook_cancelled", "timedOut": True}
        with tempfile.TemporaryDirectory() as tmp, \
                mock.patch.object(skill_review, "STATE_DIR", Path(tmp) / "state"), \
                mock.patch.object(skill_review, "load_config", return_value={
                    **skill_review.DEFAULT_CONFIG, "wiki_dir": tmp}), \
                mock.patch.object(skill_review, "project_root", return_value=Path("/src/app")), \
                mock.patch.object(skill_review, "session_files", return_value=[Path(tmp) / "s.jsonl"]), \
                mock.patch("builtins.print") as out:
            (Path(tmp) / "s.jsonl").write_text("".join(
                json.dumps({"type": "attachment", "timestamp": ts.isoformat(), "cwd": "/src/app", "attachment": a}) + "\n"
                for ts, a in [(now - timedelta(days=20), old), *((now, a) for a in records)]))
            skill_review.cmd_measure(mock.Mock(days=7, long_days=30, no_wiki=True))
            skill_review.cmd_nudge(None)
        self.assertIn("1 timeouts, 1 failed starts in app.", out.call_args.args[0])

    def test_no_fault_gives_no_text(self):
        self.assertEqual(skill_review.hook_fault_text({}), "")


class AdviceTest(unittest.TestCase):
    """One advice came 49 times in a session, and 94 of 124 zsh warnings were false. Nothing counted them."""

    def test_the_table_shows_the_advice_that_repeats(self):
        now = datetime.now(timezone.utc)
        since = now - timedelta(days=7)

        def record(text, ts=now, kind="hook_additional_context"):
            return json.dumps({"type": "attachment", "timestamp": ts.isoformat(), "cwd": "/repo",
                               "attachment": {"type": kind, "content": [text]}}) + "\n"

        with tempfile.TemporaryDirectory() as tmp:
            first, second = Path(tmp) / "a.jsonl", Path(tmp) / "b.jsonl"
            first.write_text(record("limits: save it") * 3 + record("poll: use Monitor")
                             + record("limits: save it", now - timedelta(days=20))
                             + record("[GitNexus] 1 related symbol") + record("limits: x", kind="hook_success"))
            second.write_text(record("poll: use Monitor"))
            sessions = [skill_review.scan_session(p, now - timedelta(days=30), None, []) for p in (first, second)]
        self.assertEqual(skill_review.advice_table(sessions, since), [
            {"advice": "limits", "times": 3, "transcripts": 1, "repeated": 1, "max": 3},
            {"advice": "poll", "times": 2, "transcripts": 2, "repeated": 0, "max": 1}])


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


class WikiWriteTest(unittest.TestCase):
    """Pages written from a shell counted as 0, and their sessions as missed."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.wiki = Path(self.tmp.name).resolve() / "mywiki"
        self.page = self.wiki / "Knowledge" / "New Finding.md"
        report = self.wiki / "Reviews" / "Report.md"
        for path in (self.page, report):
            path.parent.mkdir(parents=True)
            path.write_text("x", encoding="utf-8")
        now = datetime.now(timezone.utc)
        self.since = now - timedelta(days=7)
        self.now = now
        self.ignored = [self.wiki / "Reviews"]
        self.pages = skill_review.changed_wiki_pages(self.wiki, self.ignored, self.since)

    def wiki_writes(self, command):
        transcript = Path(self.tmp.name) / "s.jsonl"
        call = [{"type": "tool_use", "name": "Bash", "input": {"command": command}}]
        transcript.write_text(line(self.now, call) + "\n", encoding="utf-8")
        return skill_review.scan_session(
            transcript, self.since, self.wiki, self.ignored, self.pages)["wiki_writes"]

    def test_finds_changed_pages_outside_the_ignored_folders(self):
        self.assertEqual(list(self.pages), [self.page])

    def test_counts_a_page_written_from_a_shell(self):
        for command in (
            f'cat > "{self.page}" <<EOF',
            "cd /x/mywiki/Knowledge; cat > 'New Finding.md' <<EOF",
            "python3 - <<EOF\nopen('Knowledge/New Finding.md', 'w').write(text)\nEOF",
        ):
            with self.subTest(command=command):
                self.assertEqual(self.wiki_writes(command), {str(self.page)})

    def test_does_not_count_a_page_that_is_only_read(self):
        self.assertEqual(self.wiki_writes(f'cat "{self.page}" 2>/dev/null'), set())


if __name__ == "__main__":
    unittest.main()
