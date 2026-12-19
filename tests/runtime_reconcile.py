#!/usr/bin/env python3
"""Hermetic regressions for changes reconciled between runtime copies."""
import ast
import pathlib
import subprocess
import tempfile
import types
import unittest
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parents[1]


def load_function(script, name, namespace):
    tree = ast.parse((ROOT / 'bin' / script).read_text())
    node = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == name)
    exec(compile(ast.Module(body=[node], type_ignores=[]), script, 'exec'), namespace)
    return namespace[name]


class ReconcileTests(unittest.TestCase):
    def test_worker_launch_keeps_both_markers(self):
        supervise = load_function('run-model', 'supervise', {'subprocess': subprocess})
        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.object(subprocess, 'Popen', side_effect=FileNotFoundError) as launch:
                self.assertEqual(supervise(['fake'], tmp, 1, 1, tmp + '/log', {'KEPT': 'yes'}),
                                 ('fake not installed', 'missing'))
            env = launch.call_args.kwargs['env']
            self.assertEqual([env[k] for k in ('AUTOPILOT_MODEL_RUN', 'MAXXFACTORY_MODEL_RUN', 'KEPT')],
                             ['1', '1', 'yes'])

    def test_merge_keeps_named_notes_and_restores_foreign_evidence(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            def git(wt, *args):
                return subprocess.run(['git', '-C', wt, *args], text=True, capture_output=True, check=True)
            git(tmp, 'init', '-q')
            paths = ['docs/notes/ENG-1/proof.txt', 'docs/notes/report.html',
                     'docs/notes/group/proof.txt', 'docs/notes/group-other/proof.txt',
                     'docs/notes/ENG-2/proof.txt']
            for name in paths:
                p = root / name
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text('base')
            git(tmp, 'add', '.')
            git(tmp, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-qm', 'base')
            for name in paths:
                (root / name).write_text('changed')
            restore = load_function('pipeline', 'restore_foreign_notes', {
                'lib': types.SimpleNamespace(git=git), 'log': lambda *args: None,
                'touches_named': lambda ticket: {'docs/notes/report.html', 'docs/notes/group/', 'docs/notes'},
            })
            restore('ENG-1', tmp)
            self.assertEqual([(root / name).read_text() for name in paths],
                             ['changed', 'changed', 'changed', 'base', 'base'])


if __name__ == '__main__':
    unittest.main()
