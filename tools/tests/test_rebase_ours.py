"""tools/rebase_ours.py: moving a branch of our own patches onto the latest main. Throwaway repositories only."""
import contextlib
import importlib
import io
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
R = importlib.import_module('rebase_ours')
P = R.P

# git exports GIT_DIR and others to a hook. A test must never reach the repository that runs it, whatever it inherited.
for _k in P.REPO_ENV:
    os.environ.pop(_k, None)

IDENTITY = {'GIT_AUTHOR_NAME': 't', 'GIT_AUTHOR_EMAIL': 't@example.invalid', 'GIT_COMMITTER_NAME': 't',
            'GIT_COMMITTER_EMAIL': 't@example.invalid', 'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_CONFIG_SYSTEM': '/dev/null'}


def git(cwd, *a):
    r = subprocess.run(['git', *a], cwd=cwd, capture_output=True, text=True, env=P.clean_env(**IDENTITY))
    assert r.returncode == 0, f'git {a}: {r.stdout}{r.stderr}'
    return r.stdout.strip()


class RebaseOurs(unittest.TestCase):
    """`upstream` holds main; `clone` holds main and the branch `ours`. Patches are plain files here: which of them
    nxnative already has is the one question that needs an engine, so `landed_patches` is replaced."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        env = mock.patch.dict(os.environ, IDENTITY)
        env.start(); self.addCleanup(env.stop)
        self.landed = mock.patch.object(R, 'landed_patches', return_value=[])
        self.landed_mock = self.landed.start(); self.addCleanup(self.landed.stop)
        self.upstream, self.clone = Path(tmp.name) / 'upstream', Path(tmp.name) / 'clone'
        self.upstream.mkdir()
        git(self.upstream, 'init', '-q', '-b', 'main')
        self.commit(self.upstream, 'base', {'app.txt': 'one\n', 'patches/series': '0001-a.patch\n', 'patches/0001-a.patch': 'a\n'})
        git(Path(tmp.name), 'clone', '-q', '-o', 'upstream', str(self.upstream), str(self.clone))
        git(self.clone, 'switch', '-q', '-c', 'ours')
        self.commit(self.clone, 'our patch', {'patches/series': '0001-a.patch\n0002-ours.patch\n', 'patches/0002-ours.patch': 'ours\n'})

    def commit(self, repo, message, files):
        for name, text in files.items():
            path = repo / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
            git(repo, 'add', name)
        git(repo, 'commit', '-q', '-m', message)

    def run_tool(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = R.main(['--repo', str(self.clone)])
        return code, out.getvalue()

    def series(self):
        return (self.clone / 'patches/series').read_text().split()

    def head(self):
        return git(self.clone, 'rev-parse', 'HEAD')

    def test_moves_the_branch_onto_the_latest_main_and_keeps_a_backup(self):
        self.commit(self.upstream, 'app change', {'app.txt': 'two\n'})
        old = self.head()
        code, out = self.run_tool()
        self.assertEqual(code, 0, out)
        self.assertEqual((self.clone / 'app.txt').read_text(), 'two\n')
        self.assertEqual(git(self.clone, 'merge-base', 'HEAD', 'upstream/main'), git(self.upstream, 'rev-parse', 'main'))
        backup = git(self.clone, 'tag', '--list', 'backup/ours/*')
        self.assertEqual(git(self.clone, 'rev-parse', backup), old)
        self.assertIn(backup, out)

    def test_nothing_new_changes_nothing(self):
        old = self.head()
        code, out = self.run_tool()
        self.assertEqual((code, self.head()), (0, old), out)
        self.assertEqual(git(self.clone, 'tag', '--list'), '')

    def test_a_patch_added_on_both_sides_goes_before_ours_without_a_stop(self):
        self.commit(self.upstream, 'their patch', {'patches/series': '0001-a.patch\n0002-theirs.patch\n', 'patches/0002-theirs.patch': 'theirs\n'})
        code, out = self.run_tool()
        self.assertEqual(code, 0, out)
        self.assertEqual(self.series(), ['0001-a.patch', '0002-theirs.patch', '0002-ours.patch'])

    def test_a_patch_nxnative_already_has_is_dropped_in_a_commit_of_its_own(self):
        self.commit(self.upstream, 'their backport', {'patches/series': '0001-a.patch\n0002-theirs.patch\n', 'patches/0002-theirs.patch': 'theirs\n'})
        self.landed_mock.return_value = ['0002-theirs.patch']
        code, out = self.run_tool()
        self.assertEqual(code, 0, out)
        self.assertEqual(self.series(), ['0001-a.patch', '0002-ours.patch'])
        self.assertFalse((self.clone / 'patches/0002-theirs.patch').exists())
        self.assertIn('0002-theirs.patch', git(self.clone, 'log', '-1', '--format=%B'))
        self.assertEqual(git(self.clone, 'status', '--porcelain'), '')

    def test_a_real_conflict_stops_and_a_second_run_finishes(self):
        self.commit(self.clone, 'our app change', {'app.txt': 'ours\n'})
        self.commit(self.upstream, 'their app change', {'app.txt': 'theirs\n'})
        code, out = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn('app.txt', out)
        self.assertIn('our app change', out)
        code, out = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn('git rebase --continue', out)
        (self.clone / 'app.txt').write_text('both\n')
        git(self.clone, 'add', 'app.txt')
        git(self.clone, '-c', 'core.editor=true', 'rebase', '--continue')
        code, out = self.run_tool()
        self.assertEqual(code, 1, out)       # a hand-made resolution is shown for a look, never passed as proven
        self.assertIn('app.txt', out)

    def test_a_new_pin_on_main_says_to_move_the_nxnative_fork_first(self):
        self.commit(self.clone, 'our engine', {'.upstream-ref': 'b' * 40 + '\n'})
        self.commit(self.upstream, 'newer pin', {'.upstream-ref': 'c' * 40 + '\n'})
        code, out = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn('NX2Apple moved to nxnative ' + 'c' * 40, out)

    def test_a_lost_change_is_reported(self):
        self.commit(self.upstream, 'app change', {'app.txt': 'two\n'})
        old, base = self.head(), git(self.clone, 'merge-base', 'HEAD', 'upstream/main')
        self.assertEqual(self.run_tool()[0], 0)
        self.assertEqual(R.differences(self.clone, old, base, 'upstream/main', dropped=[]), [])
        (self.clone / 'patches/0002-ours.patch').write_text('changed\n')
        self.commit(self.clone, 'damage', {'app.txt': 'damaged\n', 'patches/0002-ours.patch': 'changed\n'})
        self.assertEqual(R.differences(self.clone, old, base, 'upstream/main', dropped=[]), ['app.txt', 'patches/0002-ours.patch'])

    def test_a_patch_of_ours_below_one_of_mains_is_reported_on_every_run(self):
        self.commit(self.clone, 'ours in the wrong place', {'patches/series': '0000-ours.patch\n0001-a.patch\n0002-ours.patch\n', 'patches/0000-ours.patch': 'x\n'})
        code, out = self.run_tool()          # nothing new on main
        self.assertEqual(code, 1)
        self.assertIn('0000-ours.patch', out)
        self.commit(self.upstream, 'app change', {'app.txt': 'two\n'})
        code, out = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn('0000-ours.patch', out)

    def test_our_patches_are_listed_as_the_top_of_the_queue(self):
        code, out = self.run_tool()
        self.assertEqual(code, 0, out)
        self.assertIn('ours, on top: 0002-ours.patch', out)

    def test_refuses_main_and_uncommitted_work(self):
        (self.clone / 'app.txt').write_text('unsaved\n')
        code, out = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn('app.txt', out)
        self.assertEqual((self.clone / 'app.txt').read_text(), 'unsaved\n')
        git(self.clone, 'restore', 'app.txt')
        git(self.clone, 'switch', '-q', 'main')
        code, out = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn('main', out)


class LandedPatches(unittest.TestCase):
    """With a small nxnative and a fork of it: main's backport is made on top of main's other patches, and our newer pin, a commit only the fork
    has, has the same change already."""

    def test_a_backport_is_recognized_in_a_fresh_checkout(self):
        with tempfile.TemporaryDirectory() as tmp, mock.patch.dict(os.environ, IDENTITY):
            nxnative, fork, patched, repo = (Path(tmp) / n for n in ('nxnative', 'fork', 'patched', 'repo'))
            for r in (nxnative, repo):
                r.mkdir(); git(r, 'init', '-q', '-b', 'main')

            def commit(where, message, files):
                for name, text in files.items():
                    (where / name).parent.mkdir(parents=True, exist_ok=True)
                    (where / name).write_text(text)
                    git(where, 'add', name)
                git(where, 'commit', '-q', '-m', message)
                return git(where, 'rev-parse', 'HEAD')

            def patch():
                return subprocess.run(['git', 'format-patch', '-1', '--stdout'], cwd=patched, capture_output=True, text=True, check=True).stdout

            def host(size, local=''):
                return f'int a;\nint size = {size};\nint b;\n' + 'int filler;\n' * 20 + local

            old_pin = commit(nxnative, 'old', {'host.c': host(8)})
            for r in (patched, fork):
                git(Path(tmp), 'clone', '-q', str(nxnative), str(r))
            commit(patched, 'local', {'host.c': host(8, 'int local;\n')})
            local = patch()
            commit(patched, 'fix the size', {'host.c': host(32, 'int local;\n')})
            backport = patch()
            new_pin = commit(fork, 'fix the size', {'host.c': host(32)})
            commit(repo, 'main', {'.upstream-ref': old_pin + '\n', 'patches/series': '0001-local.patch\n0002-size.patch\n',
                                  'patches/0001-local.patch': local, 'patches/0002-size.patch': backport})
            git(repo, 'update-ref', 'refs/remotes/upstream/main', 'HEAD')
            commit(repo, 'ours: newer pin', {'.upstream-ref': new_pin + '\n', '.engine-source': f'{fork}\n'})
            with mock.patch.object(R, 'MAIN_ENGINE', str(nxnative)):
                self.assertEqual(R.landed_patches(repo), ['0002-size.patch'])
            self.assertEqual(len(git(repo, 'worktree', 'list').splitlines()), 1)


if __name__ == '__main__':
    unittest.main()
