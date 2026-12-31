"""Synthetic ledgers. No browser is opened."""

import contextlib
import importlib.util
import io
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / 'scripts' / 'board.py'
spec = importlib.util.spec_from_file_location('board', SCRIPT)
board = importlib.util.module_from_spec(spec)
spec.loader.exec_module(board)


class BoardTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve() / 'proj'
        self.write('todo.md', '# Todo\n')

    def write(self, name, text, root=None):
        path = (root or self.root) / board.WORKFLOW / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding='utf-8')

    def cards(self):
        return [card[:3] for card in board.collect(self.root)[0]]

    def run_in(self, folder):
        out = io.StringIO()
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(folder)
        with mock.patch.object(board.webbrowser, 'open') as opened, contextlib.redirect_stdout(out):
            board.main()
        opened.assert_called_once()
        return out.getvalue()

    def test_columns_keep_the_todo_order_and_skip_templates(self):
        self.write('todo.md', '```\n## [todo] fenced\n```\n<!--\n## [todo] comment\n-->\n'
                              '## [todo] First\n## [doing] Now\n## [todo] Second\n## Notes\n')
        cards, untagged = board.collect(self.root)
        self.assertEqual([card[:2] for card in cards], [('todo', 'First'), ('doing', 'Now'), ('todo', 'Second')])
        self.assertEqual(untagged, ['Notes'])

    def test_done_reads_each_heading_form_newest_first(self):
        self.write('done.md', '# Done\n## 2026-01-02 03:04 — Old\n## [done] 2026-01-03 New\n## No date\n')
        self.assertEqual(self.cards(), [('done', 'No date', ''), ('done', 'New', '2026-01-03'), ('done', 'Old', '2026-01-02')])
        html = board.page('proj', [('', *board.collect(self.root))])
        self.assertLess(html.index('New'), html.index('Old'))
        self.assertLess(html.index('Old'), html.index('No date'))

    def test_a_handoff_shows_only_when_no_card_names_it(self):
        self.write('todo.md', '## [todo] A\n- Handoff: .localdev/workflow/handoffs/a.md\n')
        self.write('handoffs/a.md', '# a\n')
        self.write('handoffs/b.md', '# b\n')
        self.assertEqual([card[1] for card in self.cards()], ['A', 'b (handoff with no card)'])

    def test_a_handoff_name_inside_another_name_is_not_a_link(self):
        self.write('todo.md', '## [todo] A\n- Handoff: handoffs/calendar-sync.md\n')
        self.write('handoffs/calendar-sync.md', '# a\n')
        self.write('handoffs/sync.md', '# b\n')
        self.assertEqual([card[1] for card in self.cards()], ['A', 'sync (handoff with no card)'])

    def test_a_fence_on_one_line_hides_no_card(self):
        self.write('todo.md', '## [todo] A\n```npm test```\n## [doing] B\n')
        self.assertEqual([card[1] for card in self.cards()], ['A', 'B'])

    @unittest.skipIf(os.name == 'nt', 'needs a symlink')
    def test_a_worktree_that_links_the_ledger_shows_it_once(self):
        tree = self.root.parent / 'tree'
        tree.mkdir()
        (tree / '.localdev').symlink_to(self.root / '.localdev')
        out = mock.Mock(stdout=f'worktree {self.root}\nworktree {tree}\n')
        with mock.patch.object(board.subprocess, 'run', return_value=out):
            self.assertEqual(len(board.ledger_folders(tree)[0]), 1)

    def test_a_blocked_card_shows_what_it_waits_for(self):
        self.write('todo.md', '## [blocked] A\n- Assignee: main-thread\n')
        self.write('blockers.md', '# Active Blockers\n## 2026-01-01 10:00 — A\n- What I need: a decision\n')
        self.assertIn('What I need: a decision', board.collect(self.root)[0][0][3])

    def test_a_blocked_card_of_the_user_has_its_own_column_first(self):
        self.write('todo.md', '## [blocked] Vendor\n- Assignee: main-thread\n## [blocked] Decide\n- Assignee: the user\n'
                              '## [blocked] Test it\n- Assignee: user\n## [todo] Later\n- Assignee: user\n')
        self.assertEqual([card[:2] for card in self.cards()],
                         [('blocked', 'Vendor'), ('waiting', 'Decide'), ('waiting', 'Test it'), ('todo', 'Later')])
        self.assertTrue(self.run_in(self.root).startswith('Waiting for you 2, Todo 1, Doing 0, Blocked 1, Done 0'))

    def test_card_text_is_escaped(self):
        self.write('todo.md', '## [todo] <script>x</script>\n<img src=x>\n')
        html = board.page('proj', [('', *board.collect(self.root))])
        self.assertNotIn('<script>x', html)  # the page has a script of its own
        self.assertNotIn('<img', html)

    def test_a_subfolder_and_a_worktree_show_the_board_of_the_project(self):
        self.write('todo.md', '## [todo] Main card\n')
        git = ['git', '-C', str(self.root), '-c', 'user.name=T', '-c', 'user.email=t@example.invalid',
               '-c', 'commit.gpgsign=false']
        subprocess.run([*git, 'init', '-q'], check=True)
        subprocess.run([*git, 'commit', '-q', '--allow-empty', '-m', 'x'], check=True)
        tree = self.root.parent / 'tree'
        subprocess.run([*git, 'worktree', 'add', '-q', str(tree)], check=True, capture_output=True)
        self.assertIn('Todo 1, Doing 0', self.run_in(tree))  # the worktree has no ledger of its own
        self.write('todo.md', '## [doing] Tree card\n', tree)
        (self.root / 'src').mkdir()
        self.assertIn('Todo 1, Doing 1', self.run_in(self.root / 'src'))
        html = (self.root / board.WORKFLOW / 'board.html').read_text(encoding='utf-8')
        self.assertIn('Tree card<small>tree</small>', html)

    def line(self, folder=None):
        run = subprocess.run([sys.executable, '-I', SCRIPT, '--line', folder or self.root], capture_output=True, check=True)
        return run.stdout.decode('utf-8').strip()

    def test_the_line_names_the_card_its_count_and_the_next_step(self):
        self.assertEqual(self.line(), '')
        self.write('todo.md', '## [doing] Plain\n\n## [doing] Tools\n- DoD: works\n- [x] Git\n- [ ] Plugins\x1b[31m\n- [ ] Docs\n')
        self.assertEqual(self.line(), '▶ Tools 1/3 · next: Plugins[31m · 1 more in doing')
        self.write('todo.md', '## [doing] Tools\n- [x] Git\n- [X] Docs\n')
        self.assertEqual(self.line(), '▶ Tools 2/2')
        self.write('todo.md', '## [doing] Plain\n')
        self.assertEqual(self.line(), '▶ Plain')
        self.assertEqual(self.line(Path(self.root.anchor)), '', 'no ledger, no text')

    def test_the_line_updates_a_page_that_exists_and_makes_no_new_one(self):
        page = self.root / board.WORKFLOW / 'board.html'
        self.write('todo.md', '## [doing] Tools\n- [ ] Git\n')
        self.line()
        self.assertFalse(page.exists())
        self.run_in(self.root)
        self.assertIn('<small>0/1</small>', page.read_text(encoding='utf-8'))
        self.write('todo.md', '## [doing] Tools\n- [x] Git\n')
        os.utime(page, (1, 1))
        self.line()
        self.assertIn('<small>1/1</small>', page.read_text(encoding='utf-8'))
        written = page.stat().st_mtime_ns
        self.line()
        self.assertEqual(page.stat().st_mtime_ns, written, 'no change in the ledgers, no new page')

    def next_turn(self, **event):
        with mock.patch.object(board.sys, 'stdin', io.StringIO(board.json.dumps(event))):
            return board.orchestrate('next', self.root)

    def test_orchestrate_goes_on_until_each_card_is_done_or_blocked(self):
        self.write('todo.md', '## [doing] A\n## [todo] B\n## [blocked] C\n- Assignee: user\n')
        self.write('handoffs/old.md', '# Handoff\n')
        self.assertEqual(self.next_turn(), '', 'no turn starts before the command')
        self.assertIn('2 open cards', board.orchestrate('start', self.root))
        self.assertEqual(self.next_turn(background_tasks=[{'type': 'subagent'}]), '')
        self.assertEqual(board.json.loads(self.next_turn(background_tasks=[]))['decision'], 'block')
        self.write('todo.md', '## [blocked] C\n- Assignee: user\n')
        self.assertEqual(self.next_turn(), '')
        self.write('todo.md', '## [todo] D\n')
        self.assertEqual(self.next_turn(), '', 'a finished run stays off')

    def test_orchestrate_stops_when_the_user_says_so_or_no_card_changes(self):
        self.write('todo.md', '## [todo] A\n- [ ] one\n- [ ] two\n')
        board.orchestrate('start', self.root)
        board.orchestrate('stop', self.root)
        self.assertEqual(self.next_turn(), '')
        board.orchestrate('start', self.root)
        turns = [self.next_turn() for _ in range(board.MAX_SAME)]
        self.write('todo.md', '## [todo] A\n- [x] one\n- [ ] two\n')
        turns += [self.next_turn() for _ in range(board.MAX_SAME)]
        self.assertTrue(all('block' in turn for turn in turns), 'a finished step starts the count again')
        self.assertIn('no card changed', self.next_turn())
        self.assertEqual(self.next_turn(), '')

    def test_no_ledger_names_the_command_that_makes_one(self):
        empty = self.root.parent / 'empty'
        (empty / '.git').mkdir(parents=True)
        os.chdir(empty)
        self.addCleanup(os.chdir, SCRIPT.parent)
        with self.assertRaisesRegex(SystemExit, 'init-agentic'):
            board.main()


if __name__ == '__main__':
    unittest.main()
