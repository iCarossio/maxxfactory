#!/usr/bin/env python3
"""Blitz, end to end with the real pipeline, run-model and review and a fake model CLI. Hermetic: temporary config and
repo, no network, no quota. Run: python3 tests/blitz_test.py [BlitzTests.test_<name>]"""
import datetime as dt
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
BIN = ROOT / 'bin'
sys.path.insert(0, str(BIN))
import maxxfactory_lib as lib

# fakecli: a brief named <T>-impl-<n> writes a file; any other one prints the verdict in $FAKE/verdict.<model>, or approves.
# $FAKE/quota.<model> makes the model answer that its quota is used up. Every call is logged.
FAKECLI = r'''#!/bin/bash
if [ "$1" = usage ]; then echo "5h $(cat "$FAKE/used" 2>/dev/null || echo 10)% resets 2099-01-01T00:00:00+00:00"; echo "weekly 10% resets 2099-01-02T00:00:00+00:00"; exit 0; fi
if [ "$1" = models ]; then exit 0; fi
f=${2#Read the file }; f=${f%% and follow*}; n=$(basename "$f" .md)
echo "$n $4 ${CLAUDE_CONFIG_DIR:+b} $(git rev-parse --short HEAD) $(git rev-list --count HEAD)" >> "$FAKE/calls"
if [ -f "$FAKE/quota.$4" ]; then echo "usage limit reached"; exit 1; fi
case "$n" in
  *-impl-*) echo "$n" >> "work-${n%%-impl-*}.txt"; printf 'STATUS: done\nNOTES: ok\n';;
  *) if [ -f "$FAKE/verdict.$4" ]; then cat "$FAKE/verdict.$4"; else
       printf '```json\n{"verdict":"approve","unmet_criteria":[],"findings":[],"summary":"fine"}\n```\n'; fi;;
esac
'''
CHANGES = '```json\n%s\n```\n' % json.dumps({'verdict': 'changes_required', 'unmet_criteria': [], 'summary': 'bug', 'findings': [
    {'severity': 'major', 'file': 'src/a.ts', 'line': 3, 'problem': 'T-1: off by one', 'fix': 'use <='}]})
OPUS, ASTRA = 'claude-opus-5-6', 'gpt-6.3-astra'
OWNER = 'user:"go fast this week"'


class BlitzTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='maxxfactory-blitz.')
        self.addCleanup(self.tmp.cleanup)
        t = pathlib.Path(os.path.realpath(self.tmp.name))
        self.fake, self.cfg, self.repo = t / 'fake', t / 'cfg', t / 'repo'
        for d in (self.fake, self.cfg / 'harnesses', self.repo, t / 'home', t / 'claude-b'):
            d.mkdir(parents=True)
        (self.fake / 'fakecli').write_text(FAKECLI)
        (self.fake / 'fakecli').chmod(0o755)
        for cli in ('claude', 'codex', 'agy'):
            a = json.loads((ROOT / 'harnesses' / (cli + '.json')).read_text())
            keep = {k: a[k] for k in ('account_env', 'account_default', 'account_detect', 'coordinator_env', 'vendor') if k in a}
            (self.cfg / 'harnesses' / (cli + '.json')).write_text(json.dumps(dict({'vendor': 'by_model'}, **keep, name=cli, binary='fakecli',
                run={'argv': ['-p', '{prompt}', '--model', '{model}'], 'env': {}, 'output': 'stdout'}, quota_patterns=['usage limit'],
                tokens={'kind': 'none'}, usage={'kind': 'command', 'argv': ['usage'], 'groups': ['window', 'used', 'reset_iso'],
                                                'regex': r'^(\w+) (\d+)%(?: resets (\S+))?$'})))
        reg = json.loads((ROOT / 'templates' / 'models.json').read_text())
        one = lambda cli, model, level, vendor, **k: dict(cli=cli, model=model, level=level, vendor=vendor, subscription='paid', **k)
        reg.update(codex_auto_reset=False, health={}, changelog=[], models={
            'opus': one('claude', OPUS, 1, 'anthropic', no_implement=True),
            'opus-b': one('claude', OPUS, 1, 'anthropic', env={'CLAUDE_CONFIG_DIR': str(t / 'claude-b')}),
            'astra': one('codex', ASTRA, 0, 'openai'),
            'terra': one('codex', 'gpt-6-terra', 2, 'openai'),
            'gem': one('agy', 'gemini-3.5-flash', 2, 'google')})
        (self.cfg / 'models.json').write_text(json.dumps(reg))
        self.env = {k: v for k, v in os.environ.items() if not k.startswith(('MAXXFACTORY_', 'CLAUDE', 'CODEX', 'LINEAR_', 'PIPELINE_', 'GIT_'))}
        self.env.update(HOME=str(t / 'home'), PATH=str(self.fake) + os.pathsep + os.environ['PATH'], FAKE=str(self.fake), TMPDIR=str(t),
                        MAXXFACTORY_CONFIG_DIR=str(self.cfg), MAXXFACTORY_REPO=str(self.repo), MAXXFACTORY_SESSION_MODEL=OPUS,
                        MAXXFACTORY_SESSION_ID='blitz-test', MAXXFACTORY_COORDINATOR='claude', MAXXFACTORY_NO_DISCOVER='1',
                        MAXXFACTORY_TOOL_UPDATES='off', MAXXFACTORY_SWEEP='off', MAXXFACTORY_LOGIN_CHECK='off', MAXXFACTORY_GH='off', MAXXFACTORY_MDFIND='false',
                        MAXXFACTORY_PS_SPOTLIGHT='', PIPELINE_SYNC='1', GIT_AUTHOR_NAME='t', GIT_AUTHOR_EMAIL='t@localhost',
                        GIT_COMMITTER_NAME='t', GIT_COMMITTER_EMAIL='t@localhost', GIT_CONFIG_GLOBAL='/dev/null')
        self.git('init', '-qb', 'work')
        (self.repo / 'src').mkdir()
        (self.repo / 'src' / 'a.ts').write_text('base\n')
        (self.repo / 'PLAN.md').write_text('# P\n\n## Approval\nok\n')
        (self.repo / '.git' / 'info' / 'exclude').write_text('.maxxfactory/\n')
        self.git('add', '-A'); self.git('commit', '-qm', 'init')
        self.mf = self.repo / '.maxxfactory'
        (self.mf / 'tickets').mkdir(parents=True)
        self.save(branch='work', coordinator='opus', planner='opus', checks=['true'], checks_fast=['test ! -e BROKEN'], inflight={}, done=[], queue=[],
                  milestones=[], pipeline={'retry_minutes': 0, 'min_free_gb': 0, 'min_free_percent': 0, 'gc_minutes': 0})

    # ---- helpers
    def git(self, *a):
        return subprocess.run(('git', '-C', str(self.repo)) + a, env=self.env, check=True, capture_output=True, text=True).stdout.strip()

    def run_(self, script, *a, rc=0, **env):
        p = subprocess.run([str(BIN / script), *a], cwd=self.repo, env=dict(self.env, **env), capture_output=True, text=True, stdin=subprocess.DEVNULL)
        if rc is not None:
            self.assertEqual(p.returncode, rc, '%s %s\n%s\n%s\n%s' % (script, a, p.stdout, p.stderr, self.log()))
        return p.stdout + p.stderr

    def log(self):
        p = self.mf / 'pipeline' / 'pipeline.log'
        return p.read_text() if p.exists() else ''

    def state(self):
        return json.loads((self.mf / 'state.json').read_text())

    def save(self, **k):
        p = self.mf / 'state.json'
        p.write_text(json.dumps(dict(self.state() if p.exists() else {}, **k)))

    def reg(self, fn):
        p = self.cfg / 'models.json'
        r = json.loads(p.read_text()); fn(r); p.write_text(json.dumps(r))

    def tickets(self, *names, milestone=None):
        for n in names:
            (self.mf / 'tickets' / (n + '.md')).write_text('# %s title\n\nDo it.\n\nTouches: `src/%s.ts`\n\n**Acceptance**\n- works\n' % (n, n))
        s = self.state()
        s['queue'] += names
        if milestone:
            s['milestones'].append({'id': milestone, 'name': milestone, 'issues': list(names)})
        self.save(**s)

    def on(self, *a, days=2, rc=0):
        until = (dt.datetime.now() + dt.timedelta(days=days)).strftime('%Y-%m-%dT%H:%M')
        return self.run_('blitz', 'on', '--source', OWNER, '--until', until, *a, rc=rc)

    def tick(self, n=1):
        for _ in range(n):
            self.run_('pipeline', 'run', '--once')

    def calls(self, part):
        p = self.fake / 'calls'
        return [x.split() for x in p.read_text().splitlines() if part in x.split()[0]] if p.exists() else []

    def groups(self):
        return self.state()['blitz'].get('groups') or []

    def stages(self):
        return [(g['id'], g['stage'], g['tickets']) for g in self.groups()]

    def pool(self, role):
        return sorted(json.loads(self.run_('run-model', 'pool', role).splitlines()[0]))

    def expire(self):
        s = self.state(); s['blitz']['until'] = '2020-01-01T00:00:00+00:00'; self.save(**s)

    # ---- who may do what
    def test_only_the_owner_turns_it_on(self):
        far = '2099-01-01'
        self.assertIn('user:', self.run_('blitz', 'on', '--source', 'coordinator:faster', '--until', far, rc=1))
        self.assertIn('user:', self.run_('blitz', 'on', '--source', 'user:""', '--until', far, rc=1))
        self.assertIn('past', self.run_('blitz', 'on', '--source', OWNER, '--until', '2020-01-01', rc=1))
        self.assertIn('neither', self.on('--agents', 'nobody', rc=1))
        self.assertIn('no reviewer is another model', self.on('--reviewers', OPUS, rc=1))
        self.assertNotIn('blitz', self.state())
        self.assertNotIn('Blitz', (self.repo / 'PLAN.md').read_text())

    def test_named_agents_replace_the_tiers_until_the_end(self):
        before = {r: self.pool(r) for r in ('implement', 'fix', 'review', 'escalate')}
        self.assertEqual(before['implement'], ['gem', 'terra'])
        out = self.on()
        self.assertIn('no_implement', out)
        b = self.state()['blitz']
        self.assertEqual((b['agents'], b['reviewers']), (['opus', 'opus-b'], ['opus', 'opus-b', 'astra']))
        self.assertIn('go fast this week', (self.repo / 'PLAN.md').read_text())
        for role in ('plan', 'implement', 'fix', 'escalate', 'express_implement'):
            self.assertEqual(self.pool(role), ['opus', 'opus-b'], role)
        self.assertEqual(self.pool('review'), before['review'])
        self.assertEqual(self.pool('blitz_review'), ['astra', 'opus', 'opus-b'])
        self.expire()
        self.assertEqual({r: self.pool(r) for r in before}, before)
        self.assertEqual(self.pool('blitz_review'), ['astra', 'opus', 'opus-b'])  # what is owed can still be paid
        self.on('--agents', 'opus-b,terra', '--reviewers', ASTRA)
        self.assertEqual((self.pool('implement'), self.pool('blitz_review')), (['opus-b', 'terra'], ['astra']))

    def test_the_runner_accepts_named_keys_only(self):
        (self.mf / 'briefs').mkdir()
        brief = self.mf / 'briefs' / 'T-1-impl-1.md'; brief.write_text('do it\n')
        run = lambda kind, role, key, rc: self.run_('run-model', 'run', kind, str(brief), str(self.mf / 'out' / 'x.md'), '--cwd', str(self.repo),
                                                    '--issue', 'T-1', '--role', role, '--model', key, rc=rc)
        run('implement', 'implement', 'opus-b', 4)
        run('review', 'blitz_review', 'astra', 4)
        self.on('--agents', 'opus-b', '--reviewers', 'astra')
        self.assertIn('"status": "ok"', run('implement', 'implement', 'opus-b', 0))
        self.assertIn('not a reviewer the owner named', run('review', 'blitz_review', 'gem', 4))
        run('implement', 'implement', 'opus', 4)
        self.reg(lambda r: r['models']['opus-b'].update(excluded='other use'))
        self.assertIn('excluded', run('implement', 'implement', 'opus-b', 4))

    def test_the_coordinator_reserve_still_holds(self):
        self.on('--agents', 'opus', '--reviewers', 'astra')
        (self.fake / 'used').write_text('80')
        self.tickets('T-1')
        self.tick(6)
        self.assertEqual(self.calls('-impl-'), [])
        self.assertIn('coordinator_reserve', (self.mf / 'out' / 'T-1-impl-1.json').read_text())
        self.assertEqual(self.state()['inflight']['T-1']['stage'], 'implement')  # waits, never stuck for a quota

    # ---- the flow
    def test_tickets_merge_on_their_checks_and_a_group_gets_one_review(self):
        self.on('--group', '2')
        start = self.git('rev-parse', 'HEAD')
        self.tickets('T-1', 'T-2', 'T-3')
        self.tick(4)
        st = self.state()
        self.assertEqual(sorted(st['done']), ['T-1', 'T-2', 'T-3'], self.log())
        self.assertEqual(self.calls('-review-'), [])
        self.assertEqual({c[1] for c in self.calls('-impl-')}, {OPUS})
        self.tick(3)
        got = [t for g in self.groups() for t in g['tickets']]
        self.assertEqual(sorted(got), ['T-1', 'T-2', 'T-3'])
        self.assertEqual({g['stage'] for g in self.groups()}, {'approved'}, self.log())
        self.assertEqual((self.groups()[0]['base'], self.groups()[-1]['head']), (start, self.git('rev-parse', 'HEAD')))
        for g in self.groups():
            self.assertEqual(sorted(c[1] for c in self.calls(g['id'] + '-group-')), [OPUS, ASTRA])
            self.assertFalse(g.get('same_model'))
            self.assertFalse((self.repo.parent / 'repo-wt' / g['id']).exists())
        brief = (self.mf / 'briefs' / 'BLITZ-1-group-1.md').read_text()
        self.assertIn('git diff %s HEAD' % start, brief)
        self.assertIn('T-1: title', brief)
        self.assertNotIn('{{', brief)
        self.assertIn('reviewed with its group', self.git('log', '--format=%b'))

    def test_nothing_ships_before_the_review(self):
        self.on()
        self.tickets('T-1')
        self.save(gate={'list': 'true', 'run': 'true'})
        for m in (OPUS, ASTRA):
            (self.fake / ('verdict.' + m)).write_text('no verdict\n')
        self.tick(5)
        self.assertEqual(self.state()['done'], ['T-1'])
        self.assertIn('Blitz review owed', self.run_('gate', 'delivery', rc=1))
        self.assertIn('Blitz review owed', self.run_('gate', 'release', rc=1))
        self.assertNotEqual(lib.run_state(str(self.repo), self.state(), [])['state'], 'DONE')
        self.assertIn('BLITZ-1', self.run_('pipeline', 'status'))
        for _ in range(3):  # a reviewer without a verdict cools down: that is a failed try, not a missing quota
            self.assertEqual(self.groups()[0]['stage'], 'review', self.log())
            self.reg(lambda r: r.update(health={}))
            s = self.state(); s['blitz']['groups'][0]['next'] = '2020-01-01T00:00:00+00:00'; self.save(**s)
            self.tick(2)
        self.assertEqual(self.groups()[0]['stage'], 'stuck', self.log())
        self.assertIn('BLITZ-1', (self.mf / 'pipeline' / 'attention.txt').read_text())
        self.assertIn('BLITZ-1', self.run_('handoff', 'check', rc=None))
        self.assertIn('only the owner', self.run_('blitz', 'settle', 'BLITZ-1', '--by', 'x', '--source', 'coordinator:fine', '--why', 'w', rc=1))
        for m in (OPUS, ASTRA):
            (self.fake / ('verdict.' + m)).unlink()
        self.reg(lambda r: r.update(health={}))
        self.run_('blitz', 'retry', 'BLITZ-1')
        self.tick(2)
        self.assertEqual(self.groups()[0]['stage'], 'approved', self.log())
        self.assertNotIn('Blitz review owed', self.run_('gate', 'delivery', rc=None))
        self.assertEqual(lib.run_state(str(self.repo), self.state(), [])['state'], 'DONE')

    def test_findings_become_a_ticket_and_the_chain_is_bounded(self):
        self.on()
        self.tickets('T-1', milestone='m1')
        (self.fake / ('verdict.' + ASTRA)).write_text(CHANGES)
        self.tick(4)
        st = self.state()
        self.assertEqual(st['blitz']['groups'][0]['stage'], 'changes', self.log())
        self.assertIn('BLITZ-1f', st['milestones'][0]['issues'])
        text = (self.mf / 'tickets' / 'BLITZ-1f.md').read_text()
        self.assertIn('off by one', text)
        self.assertIn('Touches: `src/a.ts`', text)
        self.assertTrue(any(lib.open_tickets(st)))
        self.tick(12)
        self.assertEqual([(i, s) for i, s, _ in self.stages()], [('BLITZ-1', 'changes'), ('BLITZ-2', 'changes'), ('BLITZ-3', 'stuck')], self.log())
        self.assertIn('FIX BLITZ-1f', (self.mf / 'pipeline' / 'BLITZ-2.md').read_text())
        self.assertIn('Blitz review owed', self.run_('gate', 'delivery', rc=1))
        self.run_('blitz', 'settle', 'BLITZ-3', '--by', 'coordinator', '--source', 'coordinator:src/a.ts:3 is right', '--why', 'finding is wrong')
        self.assertEqual(lib.blitz_owed(self.state()), [])

    def test_the_coordinator_gives_the_findings_of_a_stuck_group(self):
        self.on()
        self.tickets('T-1')
        self.tick(3)
        s = self.state(); s['blitz']['groups'][0].update(stage='stuck', why='x', depth=9); self.save(**s)
        f = self.mf / 'f.md'; f.write_text('- [me] [major] src/a.ts:1 wrong -> right\n')
        self.run_('blitz', 'fix', 'BLITZ-1', str(f))
        self.tick()
        self.assertEqual((self.groups()[0]['stage'], self.groups()[0]['fix']), ('changes', 'BLITZ-1f'), self.log())

    def test_a_dropped_fix_ticket_does_not_settle_its_group(self):
        self.on()
        self.tickets('T-1', milestone='m1')
        (self.fake / ('verdict.' + ASTRA)).write_text(CHANGES)
        self.tick(4)
        self.assertEqual(self.groups()[0]['stage'], 'changes', self.log())
        settle = ('blitz', 'settle', 'BLITZ-1', '--by', 'x', '--source', 'coordinator:src/a.ts:3', '--why', 'wrong finding')
        self.assertIn('waiting for BLITZ-1f', self.run_(*settle, rc=1))
        s = self.state(); s['inflight'].pop('BLITZ-1f'); s['queue'] = []; s['milestones'][0]['issues'].remove('BLITZ-1f'); self.save(**s)
        self.assertIn('Blitz review owed', self.run_('gate', 'delivery', rc=1))
        self.assertEqual(lib.run_state(str(self.repo), self.state(), [])['state'], 'STUCK')
        s['inflight']['BLITZ-1f'] = {'stage': 'triage', 'round': 1}; s['milestones'][0]['issues'].append('BLITZ-1f'); self.save(**s)
        self.run_(*settle)
        st = self.state()
        self.assertEqual((lib.blitz_owed(st), lib.open_tickets(st)), ([], ({}, [])))

    def findings(self, *files, per=3):
        """A stuck group that gets these findings from the coordinator: `per` for each file."""
        self.on('--group', '3')
        self.tickets('T-1', milestone='m1')
        self.tick(3)
        s = self.state(); s['blitz']['groups'][0].update(stage='stuck', why='x', depth=9, by=['astra']); self.save(**s)
        f = self.mf / 'f.md'
        f.write_text(''.join('- [me] [major] %s:%d T-1: wrong %d -> right\n' % (x, n + 1, n) for n in range(per) for x in files)
                     + '- [me] [unmet] T-1: the page of src/web/b.ts says so\n')
        self.run_('blitz', 'fix', 'BLITZ-1', str(f))

    def fix_ticket(self, n):
        text = (self.mf / 'tickets' / ('BLITZ-1f%d.md' % n)).read_text()
        return text, text.split('Touches: ')[1].split('\n')[0], text.split('## Findings')[1].count('- [me]')

    def test_many_findings_become_one_ticket_per_area(self):
        self.findings('src/api/a.ts', 'src/web/b.ts', 'lib/x/c.py', 'src/web/d.ts')
        self.tick()
        g, st = self.groups()[0], self.state()
        self.assertEqual((g['stage'], g['fixes'], 'fix' in g), ('changes', ['BLITZ-1f1', 'BLITZ-1f2', 'BLITZ-1f3'], False), self.log())
        got = sorted((t[1], t[2]) for t in map(self.fix_ticket, (1, 2, 3)))
        self.assertEqual(got, [('`lib/x/c.py`', 3), ('`src/api/a.ts`', 3), ('`src/web/b.ts`, `src/web/d.ts`', 7)])  # 7: with the criterion that names b.ts
        self.assertIn('BLITZ-1f2: `', self.fix_ticket(1)[0])
        self.assertEqual(st['milestones'][0]['issues'], ['T-1'] + g['fixes'])
        self.assertEqual(sorted(st['inflight']), g['fixes'], self.log())  # side by side
        self.assertIn('fix tickets BLITZ-1f1, BLITZ-1f2, BLITZ-1f3 are merged', lib.blitz_owed(st)[0])
        s = self.state(); s['done'] += ['BLITZ-1f1', 'BLITZ-1f3']; self.assertIn('fix ticket BLITZ-1f2 is merged', lib.blitz_owed(s)[0])
        self.tick(8)
        self.assertEqual(lib.blitz_owed(self.state()), [], self.log())
        self.assertEqual([(i, s) for i, s, _ in self.stages()], [('BLITZ-1', 'changes'), ('BLITZ-2', 'approved')], self.log())
        self.assertEqual((self.mf / 'pipeline' / 'BLITZ-2.md').read_text().count('- FIX BLITZ-1f'), 3)
        self.assertIn('[BLITZ-1f2]', self.git('log', '--format=%s'))

    def test_never_more_than_six_and_never_two_with_one_file(self):
        files = ['p%d/q/f%d.py' % (i, i) for i in range(12)]
        self.findings(*files, per=4)
        self.tick()
        fixes = self.groups()[0]['fixes']
        self.assertEqual(len(fixes), 6, self.log())
        got = [self.fix_ticket(i) for i in range(1, 7)]
        named = [x for _, touches, _ in got for x in touches.replace('`', '').split(', ')]
        self.assertEqual((sorted(named), sum(n for _, _, n in got)), (sorted(files), 49))

    def test_few_findings_stay_one_ticket(self):
        self.findings('src/api/a.ts', 'src/web/b.ts', per=3)
        self.tick()
        self.assertEqual((self.groups()[0].get('fix'), self.groups()[0].get('fixes')), ('BLITZ-1f', None), self.log())

    def test_fix_tickets_wait_for_their_files_and_start_without_auto_start(self):
        self.findings('src/api/a.ts', 'src/web/b.ts', 'lib/x/c.py')
        self.run_('blitz', 'off')
        self.tickets('T-2', 'T-3')
        (self.mf / 'tickets' / 'T-2.md').write_text('# T-2 title\n\nTouches: `lib/x/c.py`\n')
        s = self.state()
        s['queue'] = ['T-3']; s['inflight']['T-2'] = {'stage': 'triage', 'round': 1}; s['pipeline'].update(auto_start=False, target_inflight=9)
        self.save(**s)
        self.tick()
        held = next('BLITZ-1f%d' % i for i in (1, 2, 3) if 'c.py' in self.fix_ticket(i)[1])
        st = self.state()
        self.assertEqual(sorted(st['inflight']), sorted(set(self.groups()[0]['fixes']) - {held} | {'T-2'}), self.log())
        self.assertIn(held, st['queue'])
        self.assertIn('T-3', st['queue'])  # the coordinator's own tickets still wait for the coordinator

    def test_the_fixes_of_one_review_count_as_one_ticket_of_the_next_group(self):
        self.findings('src/api/a.ts', 'src/web/b.ts', 'lib/x/c.py')
        self.tick()
        fixes, head = self.groups()[0]['fixes'], self.git('rev-parse', 'HEAD')
        s = self.state()
        s['inflight'] = {'T-9': {'stage': 'triage', 'round': 1}}; s['queue'] = []; s['milestones'] = []
        s['done'] = ['T-1'] + fixes + ['T-2']
        s['blitz'].update(unreviewed=fixes + ['T-2'], merged={t: {'before': head, 'sha': head} for t in fixes + ['T-2', 'T-3']})
        self.save(**s)
        self.tick()
        self.assertEqual(len(self.groups()), 1, self.log())  # four merged tickets, two units, a group of 3
        s = self.state(); s['done'].append('T-3'); s['blitz']['unreviewed'].append('T-3'); self.save(**s)
        self.tick()
        self.assertEqual(self.groups()[1]['tickets'], fixes + ['T-2', 'T-3'], self.log())

    def test_settling_closes_only_the_fix_tickets_that_do_not_move(self):
        self.findings('src/api/a.ts', 'src/web/b.ts', 'lib/x/c.py')
        self.tick()
        settle = ('blitz', 'settle', 'BLITZ-1', '--by', 'x', '--source', 'coordinator:src/a.ts:3', '--why', 'wrong finding')
        self.assertIn('waiting for BLITZ-1f1', self.run_(*settle, rc=1))
        s = self.state(); s['inflight']['BLITZ-1f2']['stage'] = 'triage'; self.save(**s)
        self.assertIn('BLITZ-1f2 closed, the group waits for BLITZ-1f1, BLITZ-1f3', self.run_(*settle))
        st, g = self.state(), self.groups()[0]
        self.assertEqual((g['stage'], g['fixes'], g['closed']), ('changes', ['BLITZ-1f1', 'BLITZ-1f3'], ['BLITZ-1f2']))
        self.assertNotIn('BLITZ-1f2', list(st['inflight']) + st['queue'] + st['milestones'][0]['issues'])
        self.assertIn('BLITZ-1f1, BLITZ-1f3 are merged', lib.blitz_owed(st)[0])
        s = st; s['inflight'] = {}; s['queue'] = []; s['done'].append('BLITZ-1f1'); self.save(**s)  # one merged, one dropped
        self.assertIn('BLITZ-1f3 was dropped', json.dumps(lib.run_state(str(self.repo), self.state(), [])))
        self.run_(*settle)
        self.assertEqual((self.groups()[0]['stage'], lib.blitz_owed(self.state())), ('approved', []))
        s = self.state(); s['blitz']['groups'][0].update(stage='changes'); s['blitz']['groups'][0].pop('fixes'); self.save(**s)
        self.assertIn('none recorded', lib.blitz_owed(self.state())[0])
        self.run_(*settle)  # no fix ticket on record: still no dead end

    def test_a_milestone_end_opens_its_group(self):
        self.on()
        self.tickets('T-1', milestone='m1')
        self.tickets('T-2', milestone='m2')
        self.save(owner_wait={'T-2': 'owner: choose the plan'})
        s = self.state(); s['queue'].append('T-9'); s['blockers'] = {'T-9': ['T-8']}; self.save(**s)  # work is left elsewhere
        self.tick(4)
        self.assertEqual(self.stages(), [('BLITZ-1', 'approved', ['T-1'])], self.log())
        self.assertIn('milestone m1 has no open ticket left', self.log())

    def test_after_the_end_owed_reviews_are_given_and_tickets_get_their_own(self):
        self.on()
        self.tickets('T-1', 'T-2')
        s = self.state(); s['queue'] = ['T-1']; self.save(**s)
        self.tick(1)
        s = self.state(); s['queue'].append('T-2'); self.save(**s)
        while 'T-1' not in self.state()['done']:
            self.tick()
        self.run_('blitz', 'off')
        self.assertIsNone(lib.blitz(self.state()))
        self.tick(2)
        first = self.groups()[0]
        self.assertEqual((first['stage'], 'T-1' in first['tickets']), ('approved', True), self.log())
        self.save(pipeline=dict(self.state()['pipeline'], auto_merge=True, auto_start=True))
        self.tickets('T-3')
        self.tick(6)
        self.assertIn('T-3', self.state()['done'])
        self.assertEqual(len(self.calls('T-3-review-1')), 1, self.log())
        self.assertEqual(lib.blitz_owed(self.state()), [])

    def test_a_ticket_a_reviewer_approved_is_not_owed_again(self):
        wt = self.repo.parent / 'repo-wt' / 'T-1'
        self.save(pipeline=dict(self.state()['pipeline'], hold_merge=['T-1']))
        self.tickets('T-1')
        self.run_('pipeline', 'wt', 'T-1'); self.run_('pipeline', 'start', 'T-1')
        self.tick(3)
        self.assertEqual(self.state()['inflight']['T-1']['stage'], 'approved', self.log())
        self.assertTrue(wt.exists())
        self.on()
        self.run_('pipeline', 'merge', 'T-1', 'feat: x', 'y')
        self.assertEqual(lib.blitz_owed(self.state()), [])

    # ---- quota
    def test_no_quota_waits_for_the_reset_and_credits_are_used(self):
        self.on('--reviewers', 'astra')
        self.tickets('T-1')
        (self.fake / ('quota.' + ASTRA)).write_text('')
        self.tick(8)
        g = self.groups()[0]
        self.assertEqual(g['stage'], 'review', self.log())
        self.assertTrue(lib.parse_time(g['next']) > lib.now())
        n = len(self.calls('BLITZ-1-group-'))
        self.assertEqual(n, 1)
        self.reg(lambda r: r.update(extra_credits={'codex/default': {'until': None, 'source': 'user:"use them"', 'set': 'x'}}))
        (self.fake / ('quota.' + ASTRA)).unlink()
        s = self.state(); s['blitz']['groups'][0]['next'] = '2020-01-01T00:00:00+00:00'; self.save(**s)
        self.tick(2)
        self.assertEqual(self.groups()[0]['stage'], 'approved', self.log())
        self.assertEqual(self.state()['credit_runs'][-1]['role'], 'blitz_review')

    def test_agents_out_of_quota_do_not_make_tickets_stuck(self):
        self.on()
        (self.fake / ('quota.' + OPUS)).write_text('')
        self.tickets('T-1')
        self.tick(8)
        v = self.state()['inflight']['T-1']
        self.assertEqual((v['stage'], bool(v.get('waits'))), ('implement', True), self.log())

    def test_a_group_read_only_by_the_authors_model_is_named(self):
        self.on()
        (self.fake / ('quota.' + ASTRA)).write_text('')
        self.tickets('T-1')
        self.tick(5)
        g = self.groups()[0]
        self.assertEqual((g['stage'], g.get('same_model')), ('approved', True), self.log())
        self.assertIn('approved only by the model that wrote the code: BLITZ-1', self.run_('blitz', 'status'))

    def test_merges_recorded_out_of_order_stay_in_the_range(self):
        self.on('--group', '2')
        shas = [self.git('rev-parse', 'HEAD')]
        for i in (1, 2):
            (self.repo / ('f%d' % i)).write_text('x'); self.git('add', '-A'); self.git('commit', '-qm', 'c%d' % i); shas.append(self.git('rev-parse', 'HEAD'))
        s = self.state()
        s['done'] = ['T-1', 'T-2']
        s['blitz'].update(unreviewed=['T-2', 'T-1'], merged={'T-2': {'before': shas[1], 'sha': shas[2]}, 'T-1': {'before': shas[0], 'sha': shas[1]}})
        self.save(**s)
        self.tick()
        self.assertEqual((self.groups()[0]['base'], self.groups()[0]['head']), (shas[0], shas[2]))


if __name__ == '__main__':
    unittest.main()
