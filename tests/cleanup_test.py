"""Hermetic cleanup and recovery regressions; no model or user configuration."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'bin'))
import cleanup_lib as cleanup

REAL_BUSY = cleanup.Processes.busy


class CleanupTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name).resolve()
        self.repo = self.root / 'repo'
        self.repo.mkdir()
        self.git(self.repo, 'init', '-q', '-b', 'main')
        self.git(self.repo, 'config', 'user.name', 'Test')
        self.git(self.repo, 'config', 'user.email', 'test@example.com')
        (self.repo / 'source').write_text('base\n')
        (self.repo / '.gitignore').write_text('.env\nnode_modules/\n.maxxfactory/\n')
        self.git(self.repo, 'add', '.')
        self.git(self.repo, 'commit', '-qm', 'base')
        self.processes = patch.object(cleanup.Processes, 'busy', return_value=None)
        self.processes.start()
        self.addCleanup(self.processes.stop)

    def git(self, repo, *args):
        return subprocess.check_output(['git', '-C', str(repo), *args], stderr=subprocess.PIPE).decode().strip()

    def state(self, repo, **values):
        folder = Path(repo) / '.maxxfactory'
        folder.mkdir(exist_ok=True)
        (folder / 'state.json').write_text(json.dumps(values))

    def wt(self, name='old', outside=False):
        path = self.root / ('outside' if outside else 'repo-wt') / name
        self.git(self.repo, 'worktree', 'add', '-qb', name, str(path), 'main')
        self.old(path)
        return path

    def old(self, path):
        for root, dirs, files in os.walk(path):
            for name in dirs + files:
                os.utime(Path(root) / name, (time.time() - 172800,) * 2, follow_symlinks=False)
        os.utime(path, (time.time() - 172800,) * 2, follow_symlinks=False)

    def collect(self, **kw):
        return cleanup.collect(str(self.repo), **kw)

    def test_registered_scope_and_stale_base(self):
        inside, outside = self.wt(), self.wt('other', outside=True)
        self.state(self.repo, branch='deleted-project')
        self.collect(dry=True, within=str(inside.parent))
        self.assertTrue(inside.exists())
        self.collect(within=str(inside.parent))
        self.assertFalse(inside.exists())
        self.assertTrue(outside.exists())

    def test_detached_queue_locked_and_operations(self):
        queued = self.wt('queued')
        self.git(queued, 'checkout', '--detach')
        self.state(queued, branch='old-name', queue=['ENG-1'])
        locked = self.wt('locked')
        self.git(self.repo, 'worktree', 'lock', str(locked))
        paused = self.wt('paused')
        Path(self.git(paused, 'rev-parse', '--git-path', 'MERGE_HEAD')).write_text(self.git(paused, 'rev-parse', 'HEAD'))
        for path in (queued, locked, paused):self.old(path)
        self.collect(explicit=True, archive_orphans=True)
        self.assertTrue(all(path.exists() for path in (queued, locked, paused)))
        unresolved = self.wt('unresolved')
        blob = self.git(unresolved, 'rev-parse', 'HEAD:source')
        subprocess.run(['git', '-C', str(unresolved), 'update-index', '--index-info'],
            input=f'0 {"0" * 40}\tsource\n100644 {blob} 1\tsource\n100644 {blob} 2\tsource\n100644 {blob} 3\tsource\n',
            text=True,capture_output=True,check=True)
        before = self.git(unresolved, 'ls-files', '--unmerged')
        self.collect(explicit=True, archive_orphans=True)
        self.assertTrue(unresolved.exists())
        self.assertEqual(self.git(unresolved, 'ls-files', '--unmerged'), before)
        hidden = self.wt('hidden')
        self.git(hidden, 'update-index', '--assume-unchanged', 'source')
        (hidden / 'source').write_text('hidden work')
        self.old(hidden)
        self.collect(explicit=True, archive_orphans=True)
        self.assertEqual((hidden / 'source').read_text(), 'hidden work')

    def test_busy_and_unknown_processes_stay(self):
        wt = self.wt()
        with patch.object(cleanup.Processes, 'busy', return_value='process inspection unavailable'):
            self.collect(explicit=True, archive_orphans=True)
        self.assertTrue(wt.exists())
        child = subprocess.Popen(['sleep', '30'], cwd=wt)
        try:
            with patch.object(cleanup.Processes, 'busy', new=REAL_BUSY):
                rows = self.collect(explicit=True, archive_orphans=True)
            self.assertTrue(wt.exists(), rows)
            self.assertTrue(any('process' in why for _, _, why in rows), rows)
        finally:
            child.terminate()
            child.wait()

    def test_dirty_and_unique_commits_stay_automatic(self):
        wt = self.wt()
        (wt / 'source').write_text('work\n')
        self.old(wt)
        self.assertTrue(any(row[0] == 'orphan' for row in self.collect()))
        self.assertTrue(wt.exists())
        self.git(wt, 'commit', '-qam', 'work')
        self.old(wt)
        self.collect()
        self.assertTrue(wt.exists())
        (wt / '.gitattributes').write_text('source filter=fixture\n')
        self.git(wt, 'add', '.gitattributes')
        self.git(wt, 'commit', '-qm', 'attributes')
        (wt / 'source').write_text('filtered source')
        self.old(wt)
        rows = self.collect(explicit=True, archive_orphans=True)
        self.assertTrue(wt.exists())
        self.assertTrue(any('filter' in why for _, _, why in rows), rows)

    def test_explicit_recovery_preserves_index_private_and_untracked(self):
        wt = self.wt()
        self.git(wt, 'config', 'color.ui', 'always')
        self.git(wt, 'config', 'diff.fixture.textconv', 'printf rendered')
        (wt / '.gitattributes').write_text('source diff=fixture\n')
        self.git(wt, 'add', '.gitattributes')
        self.git(wt, 'commit', '-qm', 'custom display')
        (wt / 'source').write_text('staged\n')
        self.git(wt, 'add', 'source')
        (wt / 'source').write_text('unstaged\n')
        (wt / '.env').write_text('PRIVATE=fixture\n')
        (wt / 'new').write_bytes(b'\x00\x01binary')
        (wt / 'node_modules').mkdir()
        (wt / 'node_modules' / 'rebuild').write_text('generated')
        self.old(wt)
        rows = self.collect(explicit=True, archive_orphans=True)
        self.assertFalse(wt.exists(), rows)
        saved = next((self.repo / '.maxxfactory/gc').glob('old-*/recovery.json')).parent
        meta = json.loads((saved / 'recovery.json').read_text())
        restored = self.root / 'restored'
        self.git(self.repo, 'worktree', 'add', '--detach', str(restored), meta['recovery_ref'])
        self.git(restored, 'apply', '--index', str(saved / 'staged.patch'))
        self.git(restored, 'apply', str(saved / 'unstaged.patch'))
        with tarfile.open(saved / 'files.tgz') as archive:
            self.assertNotIn('node_modules/rebuild', archive.getnames())
            archive.extractall(restored, filter='data')
        self.assertEqual(self.git(restored, 'show', ':source'), 'staged')
        self.assertEqual((restored / 'source').read_text(), 'unstaged\n')
        self.assertEqual((restored / '.env').read_text(), 'PRIVATE=fixture\n')
        self.assertEqual((restored / 'new').read_bytes(), b'\x00\x01binary')

    def test_done_ticket_keeps_legacy_patch(self):
        wt = self.wt('ENG-1')
        self.state(self.repo, branch='main', done=['ENG-1'])
        (wt / 'left.txt').write_text('left\n')
        self.collect()
        self.assertFalse(wt.exists())
        self.assertIn('+left', next((self.repo / '.maxxfactory/gc').glob('ENG-1-*.patch')).read_text())

    def test_changed_tracked_contents_invalidate_backup(self):
        wt = self.wt()
        (wt / 'source').write_text('before\n')
        saved = cleanup.backup(str(self.repo), str(wt), self.git(wt, 'rev-parse', 'HEAD'))
        (wt / 'source').write_text('after\n')
        self.assertFalse(cleanup.verified_backup(str(wt), saved))
        self.assertTrue(wt.exists())
        saved = cleanup.backup(str(self.repo), str(wt), self.git(wt, 'rev-parse', 'HEAD'))
        self.git(wt, 'add', 'source')
        self.assertFalse(cleanup.verified_backup(str(wt), saved))

    def test_orphan_directories_logs_and_foreign_repositories(self):
        container = self.root / 'repo-wt'
        container.mkdir()
        orphan = container / 'broken'
        orphan.mkdir()
        (orphan / '.git').write_text('gitdir: /nonexistent/fixture\n')
        (orphan / 'notes').write_text('recover me')
        self.old(orphan)
        foreign = container / 'foreign'
        foreign.mkdir()
        self.git(foreign, 'init', '-q')
        self.old(foreign)
        anchor = container / 'anchor'
        anchor.mkdir()
        self.state(anchor, queue=['ENG-1'])
        self.old(anchor)
        log = container / 'old.log'
        log.write_text('evidence')
        os.utime(log, (time.time() - 172800,) * 2)
        empty = container / 'empty'
        empty.mkdir()
        self.old(empty)
        self.collect(explicit=True, archive_orphans=True)
        self.assertFalse(orphan.exists())
        self.assertFalse(log.exists())
        self.assertFalse(empty.exists())
        self.assertTrue(foreign.exists())
        self.assertTrue(anchor.exists())
        archives = list((self.repo / '.maxxfactory/gc').glob('broken-*/files.tgz'))
        with tarfile.open(archives[0]) as archive:self.assertIn('notes', archive.getnames())

    def test_symlink_roots_and_nested_repositories_stay(self):
        outside = self.root / 'unrelated'
        outside.mkdir()
        (outside / 'precious').mkdir()
        self.old(outside / 'precious')
        (self.root / 'repo-wt').symlink_to(outside, target_is_directory=True)
        self.collect(explicit=True, archive_orphans=True)
        self.assertTrue((outside / 'precious').exists())
        wt = self.wt('nested', outside=True)
        nested = wt / 'child'
        nested.mkdir()
        self.git(nested, 'init', '-q')
        self.old(wt)
        self.collect(explicit=True, archive_orphans=True)
        self.assertTrue(nested.exists())
        linked = self.wt('linked', outside=True)
        moved = self.root / 'moved'
        linked.rename(moved)
        linked.symlink_to(moved, target_is_directory=True)
        rows = self.collect(explicit=True, archive_orphans=True)
        self.assertTrue(moved.exists())
        self.assertTrue(any('symlink worktree' in why for _, _, why in rows), rows)

    def test_missing_worktree_preserves_staged_index(self):
        staged = self.wt('staged')
        (staged / 'source').write_text('uncommitted staged')
        self.git(staged, 'add', 'source')
        shutil.rmtree(staged)
        clean = self.wt('missing-clean')
        shutil.rmtree(clean)
        replaced = self.wt('replaced')
        shutil.rmtree(replaced)
        replaced.write_text('unrelated file')
        self.collect()
        registered = {row['worktree'] for row in cleanup.entries(str(self.repo))}
        self.assertIn(str(staged), registered)
        self.assertNotIn(str(clean), registered)
        self.assertIn(str(replaced), registered)
        self.assertEqual(replaced.read_text(), 'unrelated file')

    def test_closed_project_requires_delivery_proof(self):
        wt = self.wt()
        self.state(wt, branch='old', inflight={}, queue=[])
        self.old(wt)
        self.collect(explicit=True, archive_orphans=True)
        self.assertTrue(wt.exists())
        run = subprocess.run
        def proof(code):
            def invoke(args, **kw):
                if len(args) > 1 and str(args[1]).endswith('/gate'):
                    return subprocess.CompletedProcess(args, code, '', '')
                return run(args, **kw)
            return invoke
        with patch.object(cleanup.subprocess, 'run', side_effect=proof(1)):
            self.collect(explicit=True, archive_orphans=True, retire_projects=True)
        self.assertTrue(wt.exists())
        with patch.object(cleanup.subprocess, 'run', side_effect=proof(0)):
            rows = self.collect(explicit=True, archive_orphans=True, retire_projects=True)
        self.assertFalse(wt.exists(), rows)

    def test_corrupt_related_state_blocks_collection(self):
        wt = self.wt()
        self.state(wt, queue=[])
        (wt / '.maxxfactory/state.json').write_text('broken')
        with self.assertRaises(ValueError):self.collect(explicit=True, archive_orphans=True)
        self.assertTrue(wt.exists())
        self.state(wt, inflight=None, queue=None)
        self.collect()
        self.assertTrue(wt.exists())

    def test_automatic_generated_orphans_and_empty_roots(self):
        container = self.root / 'repo-wt'
        cache = container / 'leftover'
        (cache / 'node_modules').mkdir(parents=True)
        (cache / 'node_modules/dependency').write_text('rebuild')
        self.old(cache)
        self.collect()
        self.assertFalse(container.exists())

    def test_recent_nested_edits_keep_old_directory(self):
        wt = self.wt()
        (wt / 'source').write_text('recent edit')
        os.utime(wt, (time.time() - 172800,) * 2)
        self.collect(explicit=True, archive_orphans=True)
        self.assertTrue(wt.exists())

    def test_explicit_scratch_requires_untracked_local_paths(self):
        scratch = self.repo / '.tmp'
        scratch.mkdir()
        old = scratch / 'evidence.txt'
        old.write_text('save this')
        self.old(old)
        (scratch / 'recent.txt').write_text('still in use')
        pinned = scratch / 'pinned'
        pinned.mkdir()
        (pinned / 'input').write_text('required input')
        self.old(pinned)
        (self.repo / 'README.md').write_text('Tests require .tmp/pinned/input\n')
        self.git(self.repo, 'add', 'README.md')
        self.git(self.repo, 'commit', '-qm', 'document input')
        retained = scratch / 'external-input'
        retained.write_text('used by another repo')
        self.old(retained)
        self.collect(explicit=True, scratch=['.tmp'], keep=[str(retained)])
        self.assertFalse(old.exists())
        self.assertTrue((scratch / 'recent.txt').exists())
        self.assertTrue((pinned / 'input').exists())
        self.assertTrue(retained.exists())
        self.collect(explicit=True, scratch=['.tmp'], keep=['.tmp'])
        self.assertTrue(retained.exists())
        for path in ('source', '.git', '..'):
            with self.assertRaises(ValueError):self.collect(explicit=True, scratch=[path])

    def test_related_milestone_queue_protects_legacy_stash(self):
        wt = self.wt()
        self.state(wt, branch='old', milestones=[{'issues': ['ENG-1']}])
        (self.repo / 'source').write_text('legacy recovery')
        self.git(self.repo, 'stash', 'push', '-qm', 'rebase-wt-ENG-1-111-1700000000')
        cleanup.lib.gc_worktrees(str(self.repo))
        self.assertIn('rebase-wt-ENG-1', self.git(self.repo, 'stash', 'list'))
        self.assertTrue(wt.exists())


if __name__ == '__main__':
    unittest.main()
