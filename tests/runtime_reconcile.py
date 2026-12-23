#!/usr/bin/env python3
"""Hermetic regressions for runtime reconciliation and model phase policy."""
import ast
import json
import os
import pathlib
import subprocess
import tempfile
import types
import unittest
import sys
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'bin'))
import maxxfactory_lib as lib
import model_policy as policy


def load_function(script, name, namespace):
    tree = ast.parse((ROOT / 'bin' / script).read_text())
    node = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == name)
    exec(compile(ast.Module(body=[node], type_ignores=[]), script, 'exec'), namespace)
    return namespace[name]


class ReconcileTests(unittest.TestCase):
    def test_existing_coordinator_retains_identity_only_for_the_same_config(self):
        with tempfile.TemporaryDirectory() as tmp:
            config = pathlib.Path(tmp) / 'settings'
            config.mkdir()
            previous = config.with_name('previous')
            previous.symlink_to(config, target_is_directory=True)
            session = {'PRIOR_CONFIG_DIR': str(previous), 'PRIOR_SESSION_ID': 'current',
                       'PRIOR_SESSION_MODEL': 'worker', 'PRIOR_COORDINATOR': 'fixture',
                       'PRIOR_FULL_ACCESS_SESSION': 'current', 'PRIOR_REPO': tmp}
            with mock.patch.object(lib, 'CONFIG_DIR', str(config)):
                env = dict(session)
                lib.inherit_session(env)
                self.assertEqual(env['MAXXFACTORY_SESSION_ID'], 'current')
                self.assertEqual(env['MAXXFACTORY_REPO'], tmp)
                self.assertEqual(env['MAXXFACTORY_FULL_ACCESS_SESSION'], 'current')
                for override in ({'PRIOR_CONFIG_DIR': tmp}, {'MAXXFACTORY_SESSION_ID': 'other'},
                                 {'PRIOR_FULL_ACCESS_SESSION': 'other'}):
                    env = dict(session, **override)
                    lib.inherit_session(env)
                    self.assertNotIn('MAXXFACTORY_FULL_ACCESS_SESSION', env)

    def test_private_state_discovery_and_migration(self):
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(lib, 'PREVIOUS', ''):
            root = pathlib.Path(tmp)
            subprocess.run(['git', 'init', '-q', tmp], check=True)
            prior = root / '.earlier'
            prior.mkdir()
            canonical = root / '.maxxfactory'
            state = prior / 'state.json'
            state.write_text(json.dumps(dict(branch='main', inflight={}, queue=[], done=[])))
            self.assertEqual(lib.pdir(tmp), str(canonical))
            (root / '.gitignore').write_text('.earlier/\n.other/\n')
            self.assertEqual(lib.pdir(tmp), str(prior))
            other = root / '.other'
            other.mkdir()
            (other / 'state.json').write_text('{}')
            self.assertEqual(lib.pdir(tmp), str(prior))
            (other / 'state.json').write_text(state.read_text())
            with self.assertRaises(SystemExit):
                lib.migrate_project_dir(tmp)
            (other / 'state.json').unlink()
            lib.migrate_project_dir(tmp)
            self.assertTrue(prior.samefile(canonical))
            self.assertEqual(lib.previous_dir(tmp), '.earlier')
            self.assertEqual(lib.pdir(tmp), str(canonical))
            self.assertIn('nothing to migrate', lib.migrate_project_dir(tmp))

    def test_worker_launch_preserves_inherited_markers(self):
        supervise = load_function('run-model', 'supervise', {'subprocess': subprocess})
        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.object(subprocess, 'Popen', side_effect=FileNotFoundError) as launch:
                self.assertEqual(supervise(['fake'], tmp, 1, 1, tmp + '/log', {'PRIOR_MODEL_RUN': '1', 'KEPT': 'yes'}),
                                 ('fake not installed', 'missing'))
            env = launch.call_args.kwargs['env']
            self.assertEqual([env[k] for k in ('PRIOR_MODEL_RUN', 'MAXXFACTORY_MODEL_RUN', 'KEPT')],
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
            # alone, then as the lead of a batch with ENG-2 (2026-12-23): the notes of every ticket of the batch are its own
            for batch, last in ((['ENG-1'], 'base'), (['ENG-1', 'ENG-2'], 'changed')):
                for name in paths:
                    (root / name).write_text('changed')
                restore = load_function('pipeline', 'restore_foreign_notes', {
                    'lib': types.SimpleNamespace(git=git), 'log': lambda *args: None, 'members': lambda ticket: batch,
                    'touches_named': lambda ticket: {'docs/notes/report.html', 'docs/notes/group/', 'docs/notes'},
                })
                restore('ENG-1', tmp)
                self.assertEqual([(root / name).read_text() for name in paths],
                                 ['changed', 'changed', 'changed', 'base', last])


class PhasePolicyTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.repo = pathlib.Path(self.tmp.name)
        (self.repo / '.maxxfactory').mkdir()
        (self.repo / '.maxxfactory/state.json').write_text('{}')
        self.reg = {'models': {
            'planner': {'cli': 'claude', 'model': 'claude-fable-test', 'level': 0, 'vendor': 'anthropic'},
            'coord': {'cli': 'claude', 'model': 'claude-opus-test', 'level': 1, 'vendor': 'anthropic'},
            'reviewer': {'cli': 'codex', 'model': 'gpt-test-sol', 'level': 1, 'vendor': 'openai'},
        }, 'health': {}}
        env = mock.patch.dict(os.environ, {'MAXXFACTORY_SESSION_ID': 'current-session',
            'MAXXFACTORY_SESSION_MODEL': 'claude-fable-test', 'CLAUDE_MODEL': '', 'CODEX_MODEL': ''})
        env.start(); self.addCleanup(env.stop)
        patch = mock.patch.object(lib, 'load_reg', return_value=self.reg)
        patch.start(); self.addCleanup(patch.stop)

    def test_phase_defaults_and_unknown_model_fail_closed(self):
        for phase, model, allowed in [('planning', 'planner', True), ('coordinate', 'coord', True),
                ('coordinate', 'planner', False), ('planning', 'coord', False),
                ('coordinate', 'unrecognized', False)]:
            with self.subTest(phase=phase, model=model):
                self.assertEqual(policy.problem(str(self.repo), phase, model) is None, allowed)

    def test_a_model_with_two_tiers_plans_and_coordinates_without_an_exception(self):
        self.reg['models']['both'] = {'cli': 'claude', 'model': 'claude-opus-5-6', 'level': 1, 'vendor': 'anthropic'}
        for name in ('both', 'claude-opus-5-6'):
            for phase in ('planning', 'coordinate'):
                with self.subTest(name=name, phase=phase):
                    self.assertIsNone(policy.problem(str(self.repo), phase, name))
        self.assertIsNotNone(policy.problem(str(self.repo), 'planning', 'claude-opus-5-5'))
        self.assertEqual(lib.levels_of({}, {'cli': 'claude', 'model': 'claude-opus-4-20250514'}), (1,))
        with mock.patch.object(lib, 'installed', return_value=True), mock.patch.object(lib, 'project_excludes', return_value={}):
            self.assertIn('both', lib.candidates(self.reg, 'plan_review'))
            self.assertIn('both', lib.candidates(self.reg, 'coordinate'))
            self.assertNotIn('both', lib.candidates(self.reg, 'implement'))
        self.reg['models']['both']['also'] = []  # the entry's own choice wins over the table
        self.assertIsNotNone(policy.problem(str(self.repo), 'planning', 'both'))

    def test_a_new_session_cannot_inherit_the_previous_coordinator_model(self):
        (self.repo / '.maxxfactory/state.json').write_text(json.dumps({'coordinator': 'coord'}))
        with mock.patch.dict(os.environ, MAXXFACTORY_SESSION_MODEL='', CLAUDE_MODEL='', CODEX_MODEL=''):
            self.assertIn('active model unknown', policy.guard_coordinate(str(self.repo)))

    def test_approval_scope_does_not_cross_model_session_phase_or_project(self):
        repo = str(self.repo)
        with self.assertRaises(ValueError):
            policy.record(repo, 'coordinate', 'planner', 'current-session', '')
        policy.record(repo, 'planning', 'planner', 'current-session')
        self.assertIsNotNone(policy.problem(repo, 'coordinate', 'planner'))
        policy.record(repo, 'coordinate', 'planner', 'current-session', 'I approve this Tier 0 coordination exception.')
        self.assertIsNone(policy.problem(repo, 'coordinate', 'planner'))
        for phase, model, sid in [('coordinate', 'reviewer', 'current-session'),
                                  ('planning', 'coord', 'current-session'),
                                  ('coordinate', 'planner', 'new-session')]:
            with self.subTest(phase=phase, model=model, session=sid):
                self.assertFalse(policy.approved(repo, phase, model, sid))
        other = self.repo / 'other'; other.mkdir()
        self.assertFalse(policy.approved(str(other), 'coordinate', 'planner'))

    def test_transcript_catches_model_switch_despite_inherited_tier_one(self):
        transcript = self.repo / 'session.jsonl'
        transcript.write_text(json.dumps({'type': 'assistant', 'message': {'model': 'claude-opus-test'}}) + '\n'
                              + json.dumps({'type': 'assistant', 'message': {'model': 'claude-fable-test'}}) + '\n')
        event = {'cwd': str(self.repo), 'session_id': 'current-session',
                 'transcript_path': str(transcript), 'tool_input': {'command': '/runtime/bin/pipeline start ENG-1'}}
        with mock.patch.dict(os.environ, MAXXFACTORY_SESSION_MODEL='claude-opus-test', MAXXFACTORY_REPO=str(self.repo)):
            self.assertIn('Tier 0', policy.hook(event))
            event['tool_input']['command'] = '/runtime/bin/pipeline status'
            self.assertIsNone(policy.hook(event))
            event['tool_input']['command'] = '/runtime/bin/run-model run implement brief out'
            self.assertIn('Tier 0', policy.hook(event))
            event['tool_input']['command'] = '/runtime/bin/finish ENG-1 subject body'
            self.assertIn('Tier 0', policy.hook(event))
            policy.record(str(self.repo), 'coordinate', 'planner', 'current-session', 'Continue this model at Tier 0.')
            self.assertIsNone(policy.hook(event))

    def test_switching_coordinator_preserves_the_legacy_plan_author(self):
        (self.repo / '.maxxfactory/state.json').write_text(json.dumps({'coordinator': 'planner'}))
        config = self.repo / 'config'; config.mkdir()
        (config / 'models.json').write_text(json.dumps(self.reg))
        result = subprocess.run([str(ROOT / 'bin/phase-policy'), 'check', '--phase', 'coordinate',
            '--model', 'coord', '--session', 'current-session', '--record', '--repo', str(self.repo)],
            capture_output=True, text=True, env=dict(os.environ, MAXXFACTORY_CONFIG_DIR=str(config)))
        self.assertEqual(result.returncode, 0, result.stderr)
        state = json.loads((self.repo / '.maxxfactory/state.json').read_text())
        self.assertEqual((state['planner'], state['coordinator']), ('planner', 'coord'))

    def test_isolated_review_worktree_keeps_its_project_approval(self):
        repo = str(self.repo)
        subprocess.run(['git', '-C', repo, 'init', '-q'], check=True)
        subprocess.run(['git', '-C', repo, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
                        'commit', '-q', '--allow-empty', '-m', 'base'], check=True)
        policy.record(repo, 'planning', 'reviewer', 'current-session', 'Use Tier 1 for this planning review.')
        make = load_function('milestone', 'make_review_worktree', {'lib': lib, 'os': os,
            'subprocess': subprocess, 'ensure_maxxfactory_ignored': lib.ensure_ignored,
            'drop_review_worktree': lambda *a: None, 'die': self.fail})
        wt = make(repo, 'review')
        self.assertTrue(policy.approved(wt, 'planning', 'reviewer'))
        self.assertFalse(policy.approved(wt, 'coordinate', 'reviewer'))

    def test_hook_install_is_idempotent_and_preserves_other_hooks(self):
        settings = self.repo / 'settings.json'
        settings.write_text(json.dumps({'hooks': {'PreToolUse': [
            {'matcher': 'Bash', 'hooks': [{'type': 'command', 'command': 'keep-me'}]}]}}))
        with mock.patch.dict(os.environ, CLAUDE_CONFIG_DIR=str(self.repo)):
            policy.install_hook(); policy.install_hook()
        hooks = json.loads(settings.read_text())['hooks']['PreToolUse']
        commands = [h['command'] for group in hooks for h in group['hooks']]
        self.assertEqual(sum('phase-policy' in c for c in commands), 1)
        self.assertIn('keep-me', commands)

    def test_pipeline_blocks_before_mutating_the_run(self):
        main = load_function('pipeline', 'main', {'lib': lib, 'policy': policy, 'os': os, 'sys': sys})
        with mock.patch.object(lib, 'find_repo', return_value=str(self.repo)):
            with self.assertRaises(SystemExit) as stopped:
                main(['start', 'ENG-1'])
        self.assertEqual(stopped.exception.code, 2)
        config = self.repo / 'config'; config.mkdir()
        (config / 'models.json').write_text(json.dumps(self.reg))
        result = subprocess.run([str(ROOT / 'bin/finish'), 'ENG-1', 'subject', 'body'],
            capture_output=True, text=True, env=dict(os.environ, MAXXFACTORY_REPO=str(self.repo),
                                                   MAXXFACTORY_CONFIG_DIR=str(config)))
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn('Tier 0', result.stderr)
        self.assertEqual(json.loads((self.repo / '.maxxfactory/state.json').read_text()), {})

    def test_default_draw_includes_the_coordinator_login_but_never_tier_zero(self):
        with mock.patch.object(lib, 'pool', return_value=['planner', 'coord']) as draw:
            self.assertEqual(policy.default_coordinator('claude', self.reg), 'claude-opus-test')
            self.assertTrue(draw.call_args.args[0]['coordinator_as_peer'])
        self.assertNotIn('coordinator_as_peer', self.reg)

    def test_unapproved_tier_one_planning_never_starts_a_worker(self):
        config = self.repo / 'config'; config.mkdir()
        (config / 'models.json').write_text(json.dumps(self.reg))
        tools = self.repo / 'tools'; tools.mkdir()
        marker = self.repo / 'worker-started'
        fake = tools / 'codex'
        fake.write_text('#!/bin/sh\ntouch "' + str(marker) + '"\nexit 1\n')
        fake.chmod(0o700)
        brief = self.repo / 'draft-brief.md'; brief.write_text('Draft the plan only.')
        env = dict(os.environ, MAXXFACTORY_CONFIG_DIR=str(config), MAXXFACTORY_REPO=str(self.repo),
                   MAXXFACTORY_LOGIN_CHECK='off', MAXXFACTORY_GH='off', MAXXFACTORY_NO_DISCOVER='1',
                   PATH=str(tools) + os.pathsep + os.environ['PATH'])
        result = subprocess.run([str(ROOT / 'bin/run-model'), 'run', 'plan', str(brief),
                                 str(self.repo / 'draft.md'), '--cwd', str(self.repo), '--model', 'reviewer'],
                                capture_output=True, text=True, env=env)
        self.assertEqual(result.returncode, 4, result.stdout + result.stderr)
        self.assertEqual(json.loads(result.stdout)['status'], 'approval_required')
        self.assertFalse(marker.exists())

    def test_hook_missing_roster_fails_closed(self):
        event = {'cwd': str(self.repo), 'model': 'claude-fable-test',
                 'tool_input': {'command': '/runtime/bin/pipeline start ENG-1'}}
        env = dict(os.environ, MAXXFACTORY_CONFIG_DIR=str(self.repo / 'no-roster'), MAXXFACTORY_REPO=str(self.repo))
        result = subprocess.run([str(ROOT / 'bin/phase-policy'), 'hook'], input=json.dumps(event),
                                capture_output=True, text=True, env=env)
        self.assertEqual(result.returncode, 2)
        self.assertIn('no roster', result.stderr)

    def test_launcher_selects_tier_one_and_refuses_unapproved_tier_zero(self):
        import runpy
        remote = runpy.run_path(str(ROOT / 'bin/remote'))
        options = remote['coordinator_options']
        with mock.patch.object(policy, 'default_coordinator', return_value='claude-opus-test') as default:
            self.assertEqual(options([], str(self.repo))[1], 'claude-opus-test')
            default.assert_called_once()
        with self.assertRaises(SystemExit):
            options(['--model', 'claude-fable-test'], str(self.repo))


if __name__ == '__main__':
    unittest.main()
