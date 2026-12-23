#!/usr/bin/env python3
"""bin/sweep on a made-up home and temporary directory, with fake process lists and a fake docker. Nothing of the real
machine is read or removed. Run: python3 tests/sweep_test.py [SweepTests.test_<name>]"""
import contextlib
import fcntl
import importlib.machinery
import importlib.util
import io
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'bin'))
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader('mf_sweep', str(ROOT / 'bin' / 'sweep'))
sweep = importlib.util.module_from_spec(importlib.util.spec_from_loader('mf_sweep', loader))
loader.exec_module(sweep)
lib = sweep.lib

FAKE_DOCKER = r'''#!/bin/bash
echo "$*" >> "$FAKE/calls"
case "$1 $2" in
  "context inspect") cat "$FAKE/host";;
  "version --format") echo 29;;
  "ps -a") if [ "$5" = '{{.Image}}' ]; then cat "$FAKE/used"; else cat "$FAKE/containers"; fi;;
  inspect*) echo '[{"Created":"2020-01-01T00:00:00Z","State":{"FinishedAt":"'"$([[ $2 = app-late* ]] && date -u +%Y-%m-%dT%H:%M:%SZ || echo 0001-01-01T00:00:00Z)"'"}}]';;
  "images --format") cat "$FAKE/images";;
  "volume ls") cut -d'|' -f1 "$FAKE/volumes";;
  "volume inspect") cat "$FAKE/volumes";;
  "volume rm") shift 2; printf '%s\n' "$@";;
  "builder prune") [ -f "$FAKE/old" ] && [[ "$*" == *--max-used-space* ]] && { echo 'unknown flag: --max-used-space' >&2; exit 125; }; echo 'Total: 5GB';;
  "image prune") echo 'Total reclaimed space: 1GB';;
  rmi*) shift; for x in "$@"; do echo "Untagged: $x"; done;;
esac
'''


class SweepTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='maxxfactory-sweep.')
        self.addCleanup(self.tmp.cleanup)
        t = pathlib.Path(os.path.realpath(self.tmp.name))
        self.home, self.temp, self.fake, self.cfg, self.code = (t / x for x in ('home', 'temp', 'fake', 'cfg', 'code'))
        for d in (self.home, self.temp, self.fake, self.cfg, self.code):
            d.mkdir()
        self.repo = self.project('app')
        (self.fake / 'docker').write_text(FAKE_DOCKER)
        (self.fake / 'docker').chmod(0o755)
        (self.fake / 'host').write_text('unix:///var/run/docker.sock\n')
        for f in ('used', 'images', 'volumes', 'calls', 'containers'):
            (self.fake / f).write_text('')
        env = {k: v for k, v in os.environ.items() if not k.startswith(('MAXXFACTORY_', 'DOCKER_', 'XDG_', 'NODE_', 'GIT_'))}
        env.update(HOME=str(self.home), TMPDIR=str(self.temp), FAKE=str(self.fake), PATH=str(self.fake) + ':/usr/bin:/bin:/usr/sbin:/sbin',
                   MAXXFACTORY_REPO=str(self.repo), MAXXFACTORY_CONFIG_DIR=str(self.cfg), GIT_CONFIG_GLOBAL='/dev/null')
        self.paths, self.commands = ['/'], ['init']
        case = self

        def refresh(procs):
            procs.paths, procs.commands = case.paths, case.commands
        import cleanup_lib
        for p in (patch.dict(os.environ, env, clear=True), patch.object(cleanup_lib.Processes, 'refresh', refresh),
                  patch.object(sweep, 'temp_roots', lambda: [str(self.temp)]), patch.object(lib, 'CONFIG_DIR', str(self.cfg)),
                  patch.object(sweep, 'size_gb', self.size), patch.object(os, 'nice', lambda n: 0)):
            p.start(); self.addCleanup(p.stop)

    def size(self, path):
        """A file GB in a folder says how large the test wants it to be."""
        p = pathlib.Path(path, 'GB')
        return None if not p.exists() else float(p.read_text())

    def project(self, name, **state):
        p = self.code / name
        (p / '.maxxfactory' / 'pipeline').mkdir(parents=True)
        subprocess.run(['git', 'init', '-qb', 'main', str(p)], check=True)
        (p / '.git' / 'info' / 'exclude').write_text('.maxxfactory/\n')
        subprocess.run(['git', '-C', str(p), '-c', 'user.name=t', '-c', 'user.email=t@localhost', 'commit', '-q', '--allow-empty', '-m', 'x'], check=True)
        (p / '.maxxfactory' / 'state.json').write_text(json.dumps(dict({'branch': 'main', 'inflight': {}, 'queue': [], 'done': []}, **state)))
        return p

    def state(self, **k):
        f = self.repo / '.maxxfactory' / 'state.json'
        f.write_text(json.dumps(dict(json.loads(f.read_text()), **k)))

    def make(self, path, gb=None, hours=0):
        path.mkdir(parents=True)
        (path / 'file').write_text('x')
        if gb is not None:
            (path / 'GB').write_text(str(gb))
        self.age(path, hours)
        return path

    def age(self, path, hours):
        for d, dirs, files in os.walk(path, topdown=False):
            for n in dirs + files:
                os.utime(os.path.join(d, n), (time.time() - hours * 3600,) * 2)
        os.utime(path, (time.time() - hours * 3600,) * 2)

    def go(self, *a):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(sweep.main(list(a)), 0)
        return out.getvalue()

    def calls(self, part):
        return [x for x in (self.fake / 'calls').read_text().splitlines() if x.startswith(part)]

    # ---- when
    def test_a_plan_changes_nothing(self):
        big, old = self.make(self.home / '.npm/_cacache', 50), self.make(self.temp / 'playwright-x', hours=48)
        out = self.go()
        self.assertIn('would remove %s: 50.0 GB' % big, out)
        self.assertTrue(big.exists() and old.exists() and not (self.cfg / 'sweep.json').exists())
        self.assertFalse(self.calls('builder prune') + self.calls('image prune'))

    def test_one_clock_and_one_lock_for_the_machine(self):
        big = self.home / '.npm/_cacache'
        self.make(big, 50); self.go('--apply', '--due', '24')
        self.assertFalse(big.exists())
        self.make(big, 50)
        self.assertIn('not due', self.go('--apply', '--due', '24'))
        with open(self.cfg / 'sweep.lock', 'a') as f:
            fcntl.flock(f, fcntl.LOCK_EX)
            self.assertIn('another one', self.go('--apply'))
        self.assertTrue(big.exists())
        self.assertTrue(json.loads((self.cfg / 'sweep.json').read_text())['done'])

    def test_it_can_be_turned_off(self):
        big = self.make(self.home / '.npm/_cacache', 50)
        with patch.dict(os.environ, MAXXFACTORY_SWEEP='off'):
            self.assertIn('off', self.go('--apply'))
        self.assertTrue(big.exists())

    # ---- caches
    def test_a_cache_goes_only_above_the_limit_unless_space_is_low(self):
        small, big, huge = self.make(self.home / '.npm/_cacache', 9), self.make(self.home / '.cache/node-gyp', 11), self.make(self.temp / 'node-compile-cache')
        self.go('--apply')
        self.assertEqual((small.exists(), big.exists(), huge.exists()), (True, False, False))
        self.state(pipeline={'sweep_cache_gb': 5}); self.go('--apply')
        self.assertFalse(small.exists())
        self.make(small, 2); self.go('--apply', '--low')
        self.assertFalse(small.exists())

    def test_a_cache_in_use_stays(self):
        npm, go = self.make(self.home / '.npm/_cacache', 50), self.make(self.home / '.cache/go-build', 50)
        self.commands = ['node /usr/lib/node_modules/npm/bin/npm-cli.js ci --prefer-offline']; self.paths = [str(go / 'file')]
        self.go('--apply')
        self.assertTrue(npm.exists() and go.exists())
        self.commands, self.paths = ['init'], ['/']; self.go('--apply')
        self.assertFalse(npm.exists() or go.exists())

    def test_unreadable_processes_keep_every_file(self):
        npm, old = self.make(self.home / '.npm/_cacache', 50), self.make(self.temp / 'playwright-x', hours=48)
        self.paths = None; self.go('--apply', '--low')
        self.assertTrue(npm.exists() and old.exists())

    def test_links_and_a_custom_node_cache_are_not_followed(self):
        real = self.make(self.home / 'mine/_cacache', 50)
        (self.home / '.npm').mkdir(); (self.home / '.npm/_cacache').symlink_to(real)
        own = self.home / 'project'; made = self.make(own / 'v24.1.0-arm64-0a1b2c3d-501', 50); src = self.make(own / 'src', 50)
        with patch.dict(os.environ, NODE_COMPILE_CACHE=str(own)):
            self.go('--apply', '--low')
        self.assertTrue(real.exists() and src.exists())
        self.assertFalse(made.exists())

    def test_read_only_files_and_the_rest_of_a_stopped_sweep_go(self):
        big = self.make(self.home / '.npm/_cacache', 50); (big / 'ro').mkdir(); (big / 'ro/f').write_text('x'); (big / 'ro').chmod(0o500)
        rest = self.make(self.temp / (sweep.TRASH + '1-x'), hours=3)
        self.go('--apply')
        self.assertEqual((os.listdir(self.home / '.npm'), rest.exists()), ([], False))

    # ---- temporary directories
    def test_only_old_unused_leftovers_of_known_tools_go(self):
        old, new = self.make(self.temp / 'playwright-old', hours=30), self.make(self.temp / 'playwright-new', hours=8)
        used, other = self.make(self.temp / 'pytest-of-me', hours=30), self.make(self.temp / 'my-notes', hours=900)
        self.paths = [str(used / 'file')]
        self.go('--apply')
        self.assertEqual([p.exists() for p in (old, new, used, other)], [False, True, True, True])
        self.go('--apply', '--low')
        self.assertEqual([p.exists() for p in (new, used, other)], [False, True, True])

    def test_session_scratch_goes_after_a_week_without_any_change(self):
        base = self.temp / ('claude-%d' % os.getuid()) / 'code'
        old, deep, new = self.make(base / 'a', hours=200), self.make(base / 'b' / 'x' / 'y' / 'z', hours=200), self.make(base / 'c', hours=100)
        self.age(base / 'b', 200); os.utime(deep / 'file')
        self.go('--apply')
        self.assertEqual([p.exists() for p in (old, deep, new)], [False, True, True])

    # ---- Docker
    def test_docker_keeps_what_may_belong_to_another_project(self):
        (self.fake / 'images').write_text('app-test-1:latest|aaa|2020-01-01 00:00:00 +0000 UTC\nother:latest|bbb|2020-01-01 00:00:00 +0000 UTC\n')
        (self.fake / 'volumes').write_text('a' * 64 + '|2020-01-01T00:00:00Z\n')
        self.go('--apply')
        self.assertEqual(self.calls('rmi') + self.calls('volume'), [])
        self.assertEqual(self.calls('builder prune'), ['builder prune -af --max-used-space 10000MB'])
        self.assertEqual(self.calls('image prune'), ['image prune -f --filter until=48h'])
        (self.fake / 'calls').write_text(''); self.go('--apply', '--low')
        self.assertEqual(self.calls('builder prune'), ['builder prune -af'])

    def test_docker_opt_ins_take_only_old_unused_ones(self):
        now = time.strftime('%Y-%m-%d %H:%M:%S +0000 UTC')
        (self.fake / 'images').write_text(''.join('%s|%s|%s\n' % x for x in [('app-test-1:latest', 'aaa', '2020-01-01 00:00:00 +0000 UTC'),
            ('app-test-2:latest', 'bbb', now), ('app-test-3:latest', 'ccc', '2020-01-01 00:00:00 +0000 UTC'), ('other:latest', 'ddd', '2020-01-01 00:00:00 +0000 UTC')]))
        (self.fake / 'used').write_text('app-test-3\n')
        (self.fake / 'volumes').write_text('a' * 64 + '|2020-01-01T00:00:00Z\n' + 'b' * 64 + '|' + now.replace(' ', 'T', 1) + '\nnamed|2020-01-01T00:00:00Z\n')
        self.state(docker_image_only='^app-test-', pipeline={'sweep_volumes': True})
        self.go('--apply')
        self.assertEqual(self.calls('rmi'), ['rmi app-test-1:latest'])
        self.project('shop', docker_image_only='^other:'); self.go('--apply')  # the scope of a project that did not start it
        self.assertEqual(self.calls('rmi')[1:], ['rmi app-test-1:latest other:latest'])
        removed = self.calls('volume rm')
        self.assertEqual(len(removed), 2)
        self.assertIn('a' * 64, removed[0]); self.assertNotIn('b' * 64, removed[0])

    def test_only_containers_that_stopped_long_ago_go_and_volumes_stay(self):
        (self.fake / 'containers').write_text(''.join(json.dumps({'Names': n, 'ID': n * 3, 'State': s}) + '\n' for n, s in
            [('app-db', 'running'), ('app-old', 'exited'), ('app-new', 'created'), ('app-late', 'exited'), ('other-old', 'exited')]))
        self.go('--apply'); self.assertEqual(self.calls('rm'), [])  # no scope: a report only
        self.state(docker_reap_only='^app-'); self.go('--apply')
        self.assertEqual(self.calls('rm'), ['rm -f app-old', 'rm -f app-new'])
        subprocess.run([sys.executable, str(ROOT / 'bin' / 'docker-reap'), '--apply'], check=True, capture_output=True)
        self.assertEqual(self.calls('rm ')[2:], ['rm -f app-db', 'rm -f app-old', 'rm -f app-new', 'rm -f app-late'])

    def test_an_older_docker_and_a_remote_docker(self):
        (self.fake / 'old').write_text(''); self.go('--apply')
        self.assertEqual(self.calls('builder prune')[-1], 'builder prune -af --keep-storage 10000MB')
        (self.fake / 'calls').write_text(''); (self.fake / 'host').write_text('ssh://me@server\n'); self.go('--apply')
        self.assertEqual(self.calls('builder') + self.calls('image'), [])

    # ---- worktrees
    def test_only_projects_without_a_running_pipeline_are_collected(self):
        stopped, off, live = self.project('stopped'), self.project('off', pipeline={'gc_minutes': 0}), self.project('live')
        seen = []
        with open(live / '.maxxfactory/pipeline/run.lock', 'a') as f, patch.object(lib, 'gc_worktrees', lambda p, dry: seen.append((p, dry)) or []):
            fcntl.flock(f, fcntl.LOCK_EX)
            self.go('--apply'); self.go()
        self.assertEqual(seen, [(str(stopped), False), (str(stopped), True)])


if __name__ == '__main__':
    unittest.main()
