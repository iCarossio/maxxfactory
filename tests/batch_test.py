#!/usr/bin/env python3
"""Batches (small tickets that share a worktree), end to end with the real pipeline and a fake model CLI. Hermetic, as
tests/blitz_test.py, whose repo and roster it uses. Run: python3 tests/batch_test.py [BatchTests.test_<name>]"""
import json
import os
import pathlib
import re
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import blitz_test
from blitz_test import CHANGES, lib

# The implementer reads its brief: every ticket of a batch gets a file and is recorded with the command the brief gives.
# $FAKE/leave.<T>: that ticket is left out. $FAKE/blocked: the round ends blocked after the recorded tickets.
# $FAKE/skip.<T>: it says nothing about that ticket; $FAKE/empty.<T>: it records it without a change.
# $FAKE/norecord: nothing is recorded. $FAKE/fix: what a later round writes to src/fix.ts.
FAKECLI = r'''#!/bin/bash
if [ "$1" = usage ]; then echo "5h 10% resets 2099-01-01T00:00:00+00:00"; echo "weekly 10% resets 2099-01-02T00:00:00+00:00"; exit 0; fi
if [ "$1" = models ]; then exit 0; fi
f=${2#Read the file }; f=${f%% and follow*}; n=$(basename "$f" .md)
echo "$n $4 $PWD" >> "$FAKE/calls"
case "$n" in
  *-impl-1)
    ts=$(sed -n 's/^## Ticket [0-9]* of [0-9]*: \([^ ]*\) .*/\1/p' "$f")
    if [ -z "$ts" ]; then echo x > "src/${n%%-impl-*}.ts"; printf 'STATUS: done\nNOTES: ok\n'; exit 0; fi
    step=$(sed -n 's/^2\. Record it: `\([^`]*\) <ISSUE>`.*/\1/p' "$f"); left=
    for t in $ts; do
      if [ -e "$FAKE/leave.$t" ]; then left="$left
LEFT OUT: $t: no access"; continue; fi
      [ -e "$FAKE/skip.$t" ] && continue
      [ -e "$FAKE/empty.$t" ] || echo "$t" >> "src/$t.ts"; [ -e "$FAKE/norecord" ] || eval "$step $t" >&2 || exit 9
    done
    if [ -e "$FAKE/blocked" ]; then printf 'STATUS: blocked\nNOTES: a decision is missing\n'; exit 0; fi
    printf 'STATUS: done\nNOTES: ok\n%s\n' "$left";;
  *-impl-*) echo "$n" >> src/fix.ts; rm -f BROKEN; printf 'STATUS: done\nNOTES: fixed\n';;
  *) if [ -f "$FAKE/verdict.$n" ]; then cat "$FAKE/verdict.$n"; else
       printf '```json\n{"verdict":"approve","unmet_criteria":[],"findings":[],"summary":"fine"}\n```\n'; fi;;
esac
'''


class BatchTests(blitz_test.BlitzTests):
    def setUp(self):
        super().setUp()
        (self.fake / 'fakecli').write_text(FAKECLI)
        self.pipe(auto_start=True, auto_merge=True, target_inflight=1)

    def tickets(self, *names, milestone=None, size='S'):
        super().tickets(*names, milestone=milestone)
        if size:
            self.save(sizes=dict(self.state().get('sizes') or {}, **{t: size for t in names}))

    def pipe(self, **k):
        s = self.state(); s['pipeline'].update(k); self.save(**s)

    def inflight(self):
        return self.state()['inflight']

    def subjects(self, n=9):
        return [l for l in self.git('log', '-%d' % n, '--format=%s', 'work').splitlines() if l != 'init'][::-1]

    def until(self, cond, n=12):
        for _ in range(n):
            if cond():
                return
            self.tick()
        self.assertTrue(cond(), '%s\n%s' % (json.dumps(self.inflight(), indent=1), self.log()))

    def merged(self, *ts):
        self.until(lambda: set(ts) <= set(self.state()['done']))

    # ---- which tickets run together
    def test_small_tickets_of_one_area_share_a_worktree_and_get_a_commit_each(self):
        self.tickets('T-1', 'T-2', 'T-3', milestone='M1')
        self.tick()
        self.assertEqual(self.inflight()['T-1']['batch'], ['T-1', 'T-2', 'T-3'])
        self.assertEqual({v['wt'] for v in self.inflight().values()}, {str(self.repo) + '-wt/batch-T-1'})
        self.assertEqual([self.inflight()[t]['with'] for t in ('T-2', 'T-3') if t in self.inflight()], ['T-1', 'T-1'])
        self.merged('T-1', 'T-2', 'T-3')
        got = self.subjects()
        self.assertEqual([re.findall(r'\[(.*?)\]', s) for s in got], [['T-1'], ['T-2'], ['T-3']], got)
        for t, h in zip(('T-1', 'T-2', 'T-3'), self.git('log', '--reverse', '-3', '--format=%h', 'work').split()):
            self.assertEqual(self.git('show', '--format=', '--name-only', h), 'src/%s.ts' % t)
        self.assertNotIn('maxxfactory-step', self.git('log', '--format=%B', 'work'))
        self.assertEqual((self.state()['queue'], self.inflight()), ([], {}))
        self.assertEqual(len(self.calls('T-1-impl')), 1)
        self.assertEqual(self.calls('T-2-impl') + self.calls('T-3-impl'), [])
        self.assertFalse(os.path.isdir(str(self.repo) + '-wt/batch-T-1'))
        self.assertEqual(self.git('branch', '--list', 'maxxfactory/*'), '')
        self.assertEqual(len(re.findall(r'MERGED \(batch of 3\)', self.log())), 3)
        self.assertEqual(len({h['ticket'] for h in lib.ticket_history(str(self.repo), lib.now())[0]}), 3)

    def test_free_places_for_all_keep_them_apart(self):
        self.pipe(target_inflight=3)
        self.tickets('T-1', 'T-2', 'T-3')
        self.tick()
        self.assertEqual([v for v in self.inflight().values() if v.get('batch') or v.get('with')], [])
        self.assertEqual(len({v['wt'] for v in self.inflight().values()}), 3)

    def test_batch_1_turns_it_off(self):
        self.pipe(batch=1)
        self.tickets('T-1', 'T-2')
        self.tick()
        self.assertEqual(list(self.inflight()), ['T-1'])
        self.assertNotIn('batch', self.inflight()['T-1'])

    def test_a_ticket_that_waits_for_another_joins_it(self):
        self.pipe(target_inflight=4)
        self.tickets('T-1', 'T-2', 'T-3')
        self.save(blockers={'T-2': ['T-1']})
        p = self.mf / 'tickets' / 'T-3.md'
        p.write_text(p.read_text().replace('src/T-3.ts', 'src/T-1.ts'))
        self.tick()
        self.assertEqual(self.inflight()['T-1']['batch'], ['T-1', 'T-2', 'T-3'])

    def ticket_text(self, t, a, b):
        p = self.mf / 'tickets' / (t + '.md')
        p.write_text(p.read_text().replace(a, b))

    def test_large_risky_foreign_and_held_tickets_run_alone(self):
        names = ['T-%d' % i for i in range(1, 9)]
        self.tickets(*names)
        self.tickets('T-9', size=None)
        self.ticket_text('T-2', 'Do it.', 'Change the login permissions and the session token check.')
        self.ticket_text('T-3', 'src/', 'web/')
        self.ticket_text('T-4', 'Touches: `src/T-4.ts`', '')
        self.ticket_text('T-7', 'Do it.', 'Do not touch: `src/T-1.ts`')
        self.save(sizes=dict(self.state()['sizes'], **{'T-5': 'L'}))
        self.pipe(hold_merge=['T-6'])
        self.tick()
        self.assertEqual(self.inflight()['T-1']['batch'], ['T-1', 'T-8'])

    def test_the_owner_may_let_risky_tickets_in(self):
        self.tickets('T-1', 'T-2')
        self.ticket_text('T-2', 'Do it.', 'Change the login permissions and the session token check.')
        self.pipe(batch_risk=True)
        self.tick()
        self.assertEqual(self.inflight()['T-1']['batch'], ['T-1', 'T-2'])

    def test_a_batch_has_at_most_so_many_tickets_and_lines(self):
        names = ['T-%d' % i for i in range(1, 8)]
        self.tickets(*names)
        self.tick()
        self.assertEqual(self.inflight()['T-1']['batch'], names[:4])  # 4 x 150 lines
        self.pipe(batch_lines=6000, batch=3, target_inflight=2)
        self.save(inflight={}, queue=names[4:])
        self.tick()
        self.assertEqual(self.inflight()['T-5']['batch'], names[4:6])  # two places for three tickets: two in one, one in the other

    def test_lanes_do_not_mix_outside_a_blitz(self):
        for i, lane in enumerate(('direct', 'express', 'full')):
            a, b, c = ('T-%d' % (3 * i + k) for k in (1, 2, 3))
            self.save(inflight={}, queue=[])
            self.tickets(a, b, c)
            other = {'direct': 'express', 'express': 'full', 'full': 'direct'}[lane]
            self.save(lanes={a: lane, b: other, c: lane})
            self.tick()
            self.assertEqual(self.inflight()[a]['batch'], [a, c], lane)
            self.assertEqual(self.inflight()[a].get('lane'), None if lane == 'full' else lane)

    def test_a_ticket_starts_on_the_unmerged_work_of_a_batch(self):
        self.pipe(auto_merge=False)
        self.tickets('T-1', 'T-2')
        self.tickets('T-3', size='L')
        self.save(blockers={'T-3': ['T-2']})
        self.until(lambda: self.inflight().get('T-1', {}).get('stage') == 'approved')
        self.pipe(target_inflight=2)
        self.until(lambda: 'T-3' in self.inflight())
        self.assertIn('stacked on T-1', self.log())
        self.pipe(auto_merge=True)
        self.merged('T-1', 'T-2', 'T-3')
        self.assertEqual([re.findall(r'\[(.*?)\]', x) for x in self.subjects()], [['T-1'], ['T-2'], ['T-3']])
        self.assertEqual(self.git('show', '--format=', '--name-only', 'work'), 'src/T-3.ts')

    # ---- rounds
    def test_the_brief_holds_every_ticket_and_the_checks_run_once(self):
        self.tickets('T-1', 'T-2')
        self.ticket_text('T-1', '**Acceptance**', 'CHECKS: echo one >> $FAKE/checks\nCHECKS_FAST: true\n\n**Acceptance**')
        self.ticket_text('T-2', '**Acceptance**', 'CHECKS: cd src && echo two >> $FAKE/checks\nCHECKS_FAST: true\n\n**Acceptance**')
        self.pipe(final_per_ticket=True)
        self.merged('T-1', 'T-2')
        b = (self.mf / 'briefs' / 'T-1-impl-1.md').read_text()
        for x in ('## Ticket 1 of 2: T-1', '## Ticket 2 of 2: T-2', 'LEFT OUT: <ISSUE>', 'pipeline step <ISSUE>', '`src/T-1.ts`, `src/T-2.ts`'):
            self.assertIn(x, b)
        r = (self.mf / 'briefs' / 'T-1-review-1.md').read_text()
        self.assertNotIn('LEFT OUT', r)
        self.assertIn('## Ticket 2 of 2: T-2', r)
        # recorded tickets are commits: the reviewers' diff starts before them, never at HEAD
        self.assertIn('git diff %s`' % self.git('rev-list', '--max-parents=0', 'work'), r)
        ran = (self.fake / 'checks').read_text().split()
        self.assertEqual(ran[:2], ['one', 'two'])

    def test_what_the_review_changes_is_a_commit_of_its_own(self):
        (self.fake / 'verdict.T-1-review-1').write_text(CHANGES)
        self.tickets('T-1', 'T-2')
        self.merged('T-1', 'T-2')
        got = self.subjects()
        self.assertEqual(len(got), 3, got)
        self.assertIn('T-1, T-2', got[2])
        self.assertEqual(self.git('show', '--format=', '--name-only', 'work'), 'src/fix.ts')

    def test_a_branch_that_moved_keeps_a_commit_per_ticket(self):
        self.pipe(auto_merge=False)
        self.tickets('T-1', 'T-2')
        self.until(lambda: self.inflight().get('T-1', {}).get('stage') == 'approved')
        (self.repo / 'src' / 'a.ts').write_text('moved\n')
        self.git('commit', '-qam', 'chore: elsewhere')
        self.pipe(auto_merge=True)
        self.merged('T-1', 'T-2')
        self.assertEqual([re.findall(r'\[(.*?)\]', s) for s in self.subjects()], [[], ['T-1'], ['T-2']])
        self.assertEqual((self.repo / 'src' / 'a.ts').read_text(), 'moved\n')

    def test_a_refused_commit_leaves_the_batch_as_it_was(self):
        self.pipe(auto_merge=False)
        self.tickets('T-1', 'T-2')
        self.until(lambda: self.inflight().get('T-1', {}).get('stage') == 'approved')
        self.hook('commit-msg', 'echo refused by the project >&2; exit 1')
        self.assertIn('refused by the project', self.run_('pipeline', 'merge', 'T-1', 'feat: x', 'y', rc=1))
        self.assertEqual((self.subjects(), self.inflight()['T-1']['stage'], self.state()['done']), ([], 'approved', []))
        self.assertTrue(os.path.exists(self.inflight()['T-1']['wt'] + '/src/T-2.ts'))
        (self.repo / '.git' / 'hooks' / 'commit-msg').unlink()
        self.run_('pipeline', 'merge', 'T-1', 'feat: x', 'y')
        self.assertEqual([re.findall(r'\[(.*?)\]', s) for s in self.subjects()], [['T-1'], ['T-2']])

    def hook(self, name, body):
        h = self.repo / '.git' / 'hooks' / name
        h.parent.mkdir(exist_ok=True)
        h.write_text('#!/bin/sh\n' + body + '\n'); h.chmod(0o755)

    def test_the_hooks_of_the_project_see_the_change_of_each_ticket(self):
        self.pipe(auto_merge=False)
        self.tickets('T-1', 'T-2')
        self.until(lambda: self.inflight().get('T-1', {}).get('stage') == 'approved')
        self.hook('pre-commit', 'echo $(git diff --cached --name-only) with $(LC_ALL=C ls src) >> "$FAKE/hook"')
        self.run_('pipeline', 'merge', 'T-1', 'feat: x', 'y')
        self.assertEqual((self.fake / 'hook').read_text().splitlines()[:2], ['src/T-1.ts with T-1.ts a.ts', 'src/T-2.ts with T-1.ts T-2.ts a.ts'])

    def test_tickets_that_only_pass_together_become_one_commit(self):
        self.pipe(auto_merge=False)
        self.tickets('T-1', 'T-2')
        self.until(lambda: self.inflight().get('T-1', {}).get('stage') == 'approved')
        self.hook('pre-commit', 'test -e src/T-2.ts || { echo "T-2 is missing"; exit 1; }')
        self.run_('pipeline', 'merge', 'T-1', 'feat: x', 'y')
        self.assertEqual([re.findall(r'\[(.*?)\]', s) for s in self.subjects()], [['T-1', 'T-2']])
        self.assertEqual(sorted(self.git('show', '--format=', '--name-only', 'work').split()), ['src/T-1.ts', 'src/T-2.ts'])
        self.assertIn('one commit for the whole batch', self.log())

    def test_without_records_one_commit_names_every_ticket(self):
        (self.fake / 'norecord').write_text('')
        self.tickets('T-1', 'T-2')
        self.merged('T-1', 'T-2')
        self.assertEqual([re.findall(r'\[(.*?)\]', s) for s in self.subjects()], [['T-1', 'T-2']])

    # ---- leaving a batch
    def test_a_ticket_left_out_runs_alone_later(self):
        for t in ('T-1', 'T-5'):
            (self.fake / ('leave.' + t)).write_text('')
        self.tickets('T-1', 'T-2', 'T-3')
        self.merged('T-2', 'T-3')  # the lead left: the next one drives
        self.assertIn('T-1: left the batch, runs alone later: T-1: no access', self.log())
        self.assertEqual(self.state()['pipeline']['batch_solo'], ['T-1'])
        self.merged('T-1')
        self.assertEqual([re.findall(r'\[(.*?)\]', s) for s in self.subjects()], [['T-2'], ['T-3'], ['T-1']])
        self.tickets('T-4', 'T-5', 'T-6')
        self.merged('T-4', 'T-5', 'T-6')
        self.assertEqual([re.findall(r'\[(.*?)\]', s)[0] for s in self.subjects()][3:], ['T-4', 'T-6', 'T-5'])

    def test_a_ticket_nobody_worked_on_is_never_done(self):
        (self.fake / 'skip.T-2').write_text(''); (self.fake / 'empty.T-3').write_text('')
        self.tickets('T-1', 'T-2', 'T-3', 'T-4')
        self.until(lambda: 'T-4' in self.state()['done'])
        self.assertEqual(self.state()['pipeline']['batch_solo'], ['T-2', 'T-3'])
        self.assertIn('T-2: no change was made for it', self.log())
        self.assertEqual([re.findall(r'\[(.*?)\]', s) for s in self.subjects()][:2], [['T-1'], ['T-4']])
        self.assertFalse({'T-2', 'T-3'} & set(self.state()['done']))

    def test_a_skipped_ticket_without_records_leaves_too(self):
        (self.fake / 'norecord').write_text(''); (self.fake / 'skip.T-2').write_text('')
        self.tickets('T-1', 'T-2', 'T-3')
        self.until(lambda: 'T-1' in self.state()['done'])
        self.assertEqual(self.state()['pipeline']['batch_solo'], ['T-2'])
        self.assertEqual(re.findall(r'\[(.*?)\]', self.subjects()[0]), ['T-1', 'T-3'])

    def test_a_blocked_round_keeps_the_recorded_tickets(self):
        (self.fake / 'blocked').write_text(''); (self.fake / 'leave.T-2').write_text('')
        self.tickets('T-1', 'T-2')
        self.until(lambda: 'T-1' in self.state()['done'])
        self.assertEqual(self.state()['pipeline']['batch_solo'], ['T-2'])
        self.assertNotIn('T-2', self.state()['done'])

    def test_a_batch_nobody_can_do_goes_back_to_the_queue(self):
        for t in ('T-1', 'T-2'):
            (self.fake / ('leave.' + t)).write_text('')
        self.tickets('T-1', 'T-2')
        self.until(lambda: len(self.state()['pipeline'].get('batch_solo') or []) == 2)
        self.assertFalse(os.path.isdir(str(self.repo) + '-wt/batch-T-1'))
        self.assertEqual(self.subjects(), [])
        self.assertNotIn('batch', self.inflight().get('T-1', {}))

    def test_the_coordinator_takes_one_out(self):
        self.pipe(auto_merge=False)
        self.tickets('T-1', 'T-2', 'T-3')
        self.until(lambda: self.inflight().get('T-1', {}).get('stage') == 'approved')
        self.assertIn('only one in triage or stuck', self.run_('pipeline', 'unbatch', 'T-2', rc=1))
        s = self.state(); s['inflight']['T-1']['stage'] = 'triage'; self.save(**s)
        self.run_('pipeline', 'unbatch', 'T-2', 'too big')
        self.assertEqual(self.inflight()['T-1']['batch'], ['T-1', 'T-3'])
        self.assertNotIn('T-2', self.inflight())
        self.assertIn('T-2', self.state()['queue'])
        self.assertEqual(self.inflight()['T-1']['round'], 2)
        self.assertIn('Take every change made for it out', (self.mf / 'briefs' / 'T-1-impl-2.md').read_text())
        self.pipe(auto_merge=True, auto_start=False)
        self.merged('T-1', 'T-3')  # the record of T-2 is in the history of the worktree: one commit for what is left
        self.assertEqual([re.findall(r'\[(.*?)\]', s) for s in self.subjects()], [['T-1', 'T-3']])

    def test_a_member_whose_lead_is_gone_is_queued_again(self):
        self.save(inflight={'T-2': {'wt': '/nowhere', 'round': 1, 'stage': 'batched', 'with': 'T-1'}}, queue=[])
        self.pipe(auto_start=False)
        self.tick()
        self.assertEqual((self.inflight(), self.state()['queue']), ({}, ['T-2']))

    # ---- commands and guards
    def test_the_coordinator_starts_a_batch(self):
        self.pipe(auto_start=False)
        self.tickets('T-1', 'T-2', 'T-3')
        self.ticket_text('T-2', 'Do it.', 'Change the login permissions and the session token check.')
        self.save(blockers={'T-1': ['T-2']})
        self.assertIn('risk flag', self.run_('pipeline', 'batch', 'T-2', 'T-1', rc=1))
        self.assertIn('waits for T-2', self.run_('pipeline', 'batch', 'T-1', 'T-3', rc=1))
        self.assertIn('not queued', self.run_('pipeline', 'batch', 'T-3', 'T-9', rc=1))
        self.assertIn('at least two', self.run_('pipeline', 'batch', 'T-3', rc=1))
        self.pipe(batch_risk=True)
        self.run_('pipeline', 'batch', 'T-2', 'T-1')
        self.assertEqual(self.inflight()['T-2']['batch'], ['T-2', 'T-1'])
        self.assertIn('runs in the batch of T-2', self.run_('pipeline', 'merge', 'T-1', 'feat: x', 'y', rc=1))
        self.assertIn('runs in the batch of T-2', self.run_('pipeline', 'fix', 'T-1', '/dev/null', rc=1))
        self.assertIn('use pipeline merge', self.run_('finish', 'T-2', 'feat: x', 'y', rc=1))

    def test_step_records_only_a_ticket_of_the_batch_of_this_worktree(self):
        self.tickets('T-1')
        self.assertIn('not a ticket of the batch', self.run_('pipeline', 'step', 'T-1', rc=1))
        self.assertEqual(self.subjects(), [])

    def test_status_and_eta_count_the_batch_once(self):
        self.pipe(auto_merge=False)
        self.tickets('T-1', 'T-2', 'T-3')
        self.save(parallel_target=2)
        self.until(lambda: self.inflight().get('T-1', {}).get('stage') == 'approved')
        out = self.run_('pipeline', 'status')
        self.assertIn('with T-1', out)
        self.assertNotIn('driven by hand', self.run_('eta', rc=None))
        self.assertEqual(list(lib.flight_units(self.inflight())), ['T-1'])

    # ---- Blitz
    def test_a_blitz_owes_the_review_of_every_ticket(self):
        self.on('--group', '3', '--parallel', '1')
        self.tickets('T-1', 'T-2', 'T-3')
        self.save(lanes={'T-1': 'direct', 'T-2': 'express', 'T-3': 'full'})
        self.tick()
        self.assertEqual(self.inflight()['T-1']['batch'], ['T-1', 'T-2', 'T-3'])
        self.until(lambda: self.groups())
        self.assertEqual(self.groups()[0]['tickets'], ['T-1', 'T-2', 'T-3'])
        rows = (self.mf / 'pipeline' / 'BLITZ-1.md').read_text()
        shas = re.findall(r'commit `(\w+)`', rows)
        self.assertEqual([self.git('log', '-1', '--format=%s', x)[-5:] for x in shas], ['[T-1]', '[T-2]', '[T-3]'])
        self.assertEqual(self.calls('T-1-review'), [])


# the cases of the parent class run in their own file
for name in [n for n in dir(blitz_test.BlitzTests) if n.startswith('test_') and n not in BatchTests.__dict__]:
    setattr(BatchTests, name, None)

if __name__ == '__main__':
    unittest.main()
