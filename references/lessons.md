# Lessons from real runs (by symptom)

Read the section whose symptom you observe. These are facts measured on real projects; dates mark when they were learnt. Add yours at the end, with the date.

## Files change in a worktree after a round finished; check runs die with rc=143; servers vanish

**opencode ghost sessions (2026-10-25).** Without `--standalone`, `opencode run` is a client of `opencode serve --service`: sessions and their shell jobs run in the service, keep going after the client exits or is killed, and are resumed when the service restarts. Ghost sessions from earlier rounds then edit worktrees after "done" and run things like `pkill -f "npm run parity"` against every checkout. `run-model` passes `--standalone` (the adapter does). If ghosts exist: `opencode service stop`, keep it stopped (check with `pgrep -fl "opencode serve --service"`, never `opencode service status`, which starts the service; an interactive `opencode` TUI left open also restarts it), and ask the user before deleting sessions (`opencode session list` / `delete`). After a ghost, re-check every worktree it could touch: a "done" round may have been partly reverted.

## `docker version` blocks; runs report `docker_hung`; serve tests hang for everyone

**Docker can hang under many parallel container start/stop cycles (2026-10-25).** `bin/docker-up --restart` probes with a bounded `docker version` and, when the runtime runs but the daemon is silent, restarts it (on OrbStack `orb stop && orb start`, because `orb restart docker` may hang too; containers survive). If it still does not answer, kill the stuck docker clients and run it again. Implementers must never restart Docker themselves: the brief says to stop and report. Then restart the stuck checks and rounds, and `run-model reset` any model cooled during the hang. With a sufficiently sized VM (e.g. 32-64 GB), up to 5 Docker-heavy jobs at a time were fine; the hangs came with small VM memory and 3 capture-heavy suites at once.

## Docker is down after the machine restarted

**OrbStack does not always start at login (2026-11-01).** After a reboot every run died and `docker` failed with `connect: no such file or directory` on the socket. `bin/docker-up` starts the runtime and waits until the daemon answers; run it at setup, on each heartbeat and when resuming.

## Everything stalled for hours overnight, logs stopped at the same minute

**The machine slept on battery overnight.** On macOS, `caffeinate` does not prevent sleep on battery; `pmset -g log` shows `Entering Sleep ... Using Batt` (on Linux, check logind/systemd-inhibit). At setup and on each heartbeat check that the machine is on AC power (`pmset -g batt` on macOS, `/sys/class/power_supply` or `upower` on Linux); if not, tell the user at the next turn.

## A ticket's untracked file disappeared after `rebase-wt`

`git stash pop` silently does not restore an untracked file whose path now exists on the branch (e.g. a notes file both tickets create). Recover it from the stash's untracked tree (`git show <stash>^3:<path>`, or from the dangling commit after a drop) and merge the two versions. Since 2026-12-14 `rebase-wt` no longer stashes (see the last section on stash entries): that path is a rebase conflict.

## A pre-commit hook fails in `finish` although the worktree passed

"package doesn't seem to be present in your lockfile" (or missing generated code in a fresh worktree) means the checkout's dependencies are stale, not the change: run the repo's install (`yarn install --immutable`, then its codegen) and commit again before sending anything back to the implementer.

## Checks fail with `ERR_CONNECTION_REFUSED` storms

A leftover `cmd &` from the implementer restarting the same server mid-run, or a reviewer starting/stopping servers in the same worktree, or two wrappers rebuilding the same `dist/` while a third serves it. Fixes: never review and check the same worktree at the same time; before checks, make sure nothing of the implementer still runs (`ps` for the worktree path, `docker rm -f <name>`); build once and make sure no wrapper rebuilds (`serve:prod` instead of a no-build serve); each suite gets its own port, container name and checkout.

## Regeneration overwrote a ticket's generated output

Regenerate and check idempotency only with the repo's own pipeline command (as named in the ticket notes), never with a remembered list of scripts: an older list silently drops newer steps.

## All tests green, converter still wrong on real data

**Invented fixtures pass by construction (2026-10-27).** A content sync read fields that live in an undocumented metadata table and a redirects format never used in production, with all tests passing on fixtures the implementer wrote. Require fixtures sampled verbatim from real snapshots, plus one test that round-trips a real record against the current output.

## The same failing cases get "fixed" round after round with a new list each time

**Per-case harness tuning.** A literal list of pages/ids in capture or compare code that changes behaviour for exactly the failing cases, then a "metadata" file, then a "generator" with hard-coded exclusions. Ask for the general rule (derived from the content or from metadata recorded with the baseline) and a test that fails on literal paths in the harness. When the expected output itself is inconsistent and no recorded fact explains it, stop the loop early: decide that those cases become explicit, reviewed exception entries (url, field, reason) and every other case follows the derived rule. Verify exception claims against the source data with one grep before accepting them.

## A reviewer wiped a ticket's work

**Reviewers can modify the tree (2026-10-25).** A free-tier reviewer ran `git stash`, a generator, then `git stash drop && git checkout -- .`. `bin/review` snapshots and restores the tree and prints `TREE RESTORED`; discard the verdict of the reviewer flagged `modified tree`. A dropped stash is still recoverable: `git fsck --no-reflog --unreachable | grep commit`, find the `WIP on <branch>` commit, `git stash apply <sha>`.

## Reviewer verdicts contradict a quick run

Typical false positives seen: "Go regexp rejects `(?:...)`" (it doesn't), "fails" claims disproved by the saved report, findings that contradict a documented coordinator decision, demands outside the ticket's scope (third-party embeds, data owned by a human). One command, then reject in writing.

## Codex usage limits

Codex models on one ChatGPT account share one usage limit (5 h and weekly windows); `run-model usage` reads them from the session logs of each `CODEX_HOME`. `bin/codex-reset` redeems a "Full reset" through the TUI (`/usage` -> Redeem reset -> the earliest-expiring one), only when the weekly window is at 100%; `run-model` claims it by itself (standing authorization, `codex_auto_reset`). See `lessons-codex-resets.md`.

## Grok on quota

A 402 balance message is a quota, not a billing request: it cools down and comes back at the subscription renewal shown by `/usage` in an interactive `grok` session (the CLI `grok usage` needs a session id). Set the cooldown to that time instead of retrying hourly.

## OpenRouter through opencode

Only `:free` ids when the account has no credits (never `openrouter/auto` or paid ids). A model missing from models.dev must be declared under `provider.openrouter.models` in `~/.config/opencode/opencode.jsonc`.

## A Tier 1 model reviewed ticket code, a Tier 4 model was the second reviewer

**Hand-ordered pools drifted off the tier policy (2026-11-09).** The coordinator reordered the review and implement pools by hand to work around outages: a flagship (Tier 1) became a ticket code reviewer, a free-plan Mistral model (Tier 4) the second reviewer, and a balanced model (Tier 2) an implementer. The policy is one tier per role: Tier 3 implements and fixes, Tier 2 reviews ticket code, Tier 1 only plans, pre-mortems, reviews milestones and coordinates, Tier 4 only does trivial tasks. Fix: tiers are data (`level` per roster entry, `roles` in `models.json` bounded in code), pools are derived from them and drawn by credit left, `run-model --model` refuses a model outside the role's tier, and `harness pools set` is gone. When a tier is out of quota, wait for its reset or raise the CRITICAL alert; never move a role to another tier. The earlier "model ranking" of this file (it put a flagship first as a ticket reviewer) is withdrawn: the tier table decides. (The ticket code review now has one built-in, logged backup decided by `bin/review` alone: Tier 1 when no Tier 2 reviewer is eligible; see below.)

## Reviews ended INCOMPLETE twice while eligible reviewers were healthy

**2026-11-09.** Implementers claude-sonnet, codex-luna (three accounts) and claude-haiku-b; the only vendor no implementer used was Google, so `bin/review` drew agy-gemini-flash. It hit its quota (`Resets in 162h57m57s`), `run-model --model` has no fallback, and the review ended `all_failed (no verdict)` / INCOMPLETE. `reset_from_text` did not parse `162h57m57s`, so the cooldown lasted the 60 min default and the next round drew Gemini again. codex-terra-* (never implementers) were healthy the whole time. Fix: the vendor preference applies only among healthy reviewers; a reviewer without a usable verdict is replaced by the next eligible one within the same `bin/review` call; `h/m/s` durations are parsed. Then escalation made codex-terra an implementer too, leaving no Tier 2 reviewer at all: the fix makes Tier 1 the logged backup reviewer (never the coordinator's account, never an implementer) instead of waiting; the CRITICAL alert fires only when neither tier has one.

## A review was killed as `quota` while the log shows normal activity

**Quota phrases echoed by the model (2026-10-29).** A reviewer that reads this repository (or any file with "usage limit" / "rate limit exceeded" in it) prints those phrases into its log; the watchdog took them for the CLI's own quota loop and killed the run. `run-model` now counts only short plain lines without code or quote characters, three of them, before calling a run `quota`; adapter `quota_patterns` classify the final exit only. If it happens again: `run-model reset <key>` and relaunch.

## A reviewer was flagged `modified tree` but changed nothing

The fingerprint covers the whole working directory (tracked state, untracked content, HEAD). Editing the repo yourself while a review runs there (a hot fix to a script, a doc update) flags that review and discards its verdict. Edit in another checkout, or wait for the review to finish.
- 2026-11-04: `run-model wait <pool> <excluded>` knows nothing about vendors. For a plan review it returned `claude-opus-b`, another account of the planner's vendor, and `bin/review` then refused with NO_REVIEWER. Pass every key of the excluded vendor (all `claude-*` keys, including `-b` accounts) until `wait` takes a vendor filter.
- 2026-11-04: the ETA kept slipping while the tail of `stages` held eight single-item stages that nobody had re-checked. Three of those items were independent: one only needed an owner token for its live run, another only needed a plan, and the third only conflicted on generated files. `bin/eta` now prints `REPLAN:` lines (slip, serial tail, idle lanes); act on them.
- 2026-11-04: implementers that run full suites under load hit their watchdog and leave no STATUS block. One left an orphaned test runner suite, reparented to PID 1 (init / launchd), that kept running in the worktree the coordinator was about to check. After any `timeout`, list `ps -Ao ppid,pid,command | awk '$1==1'` filtered on the worktree paths, and stop those process trees before checking. The resolved work was in the tree each time: run the coordinator check instead of another implementer round.
- 2026-11-04: dead test runs can leave orphaned headless browsers or test processes reparented to PID 1 (init / launchd). On each heartbeat, list `ps -Ao ppid,pid,etime,command | awk '$1==1'` filtered on the test runner or browser binary path, and stop the trees older than one hour. A plain `kill` may not be enough; use `kill -9` for survivors.
- 2026-11-04: `bin/state implementer <ISSUE> <key>` run from inside a secondary sub-repo recorded the coordinator in that sub-repo's `.maxxfactory/state.json`, not in the project state, and still printed `ok`. `bin/review` then let the coordinator's model review a ticket it had edited. Always run `bin/state` with `MAXXFACTORY_REPO=<project repo>`, and check with `state get implementers.<ISSUE>` before the next review. Fix to make: refuse when the resolved repo is not the project's.
- 2026-11-04: in the coordinator shell, `ls` is aliased to `ls -l`, so `$(ls pattern)` builds argument lists of long-format lines (node then fails with "bad option: -rw-r--r--@"). Build file lists with `find` or `grep -l`, never with `ls`.

- **A network outage looks like every model failing.** On 2026-11-04 a DNS outage (`ENOTFOUND` on every API) turned three runs into `all_failed` and put a false cooldown on every model in the pools. Before treating `all_failed` as quotas, read the tail of one output file and run one `curl` to an API host. If it was the network: `run-model reset` each key that errored, smoke one model per vendor, and relaunch each ticket with an "interrupted, not rejected" round that keeps the partial tree. Candidate harness fix: `run-model` should detect `ENOTFOUND`/`ECONNREFUSED` in the output, classify it as `network`, retry with backoff, and set no cooldown.

- **A one-lane check queue idles the machine.** On 2026-11-05 six full checks waited behind one running check at load 5 on 16 cores. Run checks in lanes: a second lane opens while the 1-minute load is below about 0.9 x cores (`QCHECK_LANES`, `QCHECK_MAX_LOAD` in the project's `qcheck.sh`). Waiting `qcheck` processes keep the old script after an edit: stop and re-queue the critical-path ones.

- **`bin/review` does not fall back to another account of the same vendor.** On 2026-11-05 the default Codex account hit its usage limit mid-review; `bin/review` picked codex-sol, then codex-luna on the same account, and returned INCOMPLETE twice while the `-b` and `-c` accounts had quota. Workaround: `EXCLUDE=<the exhausted account's keys>`. Harness fix: on a quota failure, cool down every key of that account and retry the same vendor on the next account before giving up.

- **`restore()` loses tracked work when the ticket's new files are staged (`A`).** `snapshot()` records them in the `git stash create` commit; `restore()` runs `reset -q` (the added files become untracked), `checkout -- .`, then `stash apply`, which refuses because those files already exist untracked. Result on 2026-11-05 (after a reviewer edited the tree): every modification to tracked files was gone, only the added files were left. Recovery: find the dangling `WIP on <branch>` commit from the review start (`git fsck --unreachable`), then `git checkout <that commit> -- .` and confirm with `git diff --quiet <commit> -- .`. Harness fix: restore with `git checkout <stash> -- .` (plus the cached patch), or remove the snapshot's added paths before `stash apply`; and print the snapshot commit id in every restore message so the coordinator can recover directly.

- **Helper links in a worktree get committed.** On 2026-11-05 the coordinator linked `node_modules` and `migration/node_modules` into a migration worktree to run tests, forgot to remove them before `finish`, and the repo's ignore rule was `node_modules/` (directories only), so `finish` committed both links. Checking the commit out replaced the main checkout's installed packages with self-referencing links. Fix: untrack them, ignore rule `node_modules`, then `npm ci` in both package roots. Harness fix: `finish` must refuse to commit a symlink or any path named `node_modules`, and worktrees should get dependencies by `npm ci`, never by links.

- **A findings file built by a script can be silently missing.** On 2026-11-05 the coordinator's inline python that extracts review findings into `<ISSUE>-findings-r<n>c.md` crashed (the review file was not pure JSON) inside a backgrounded command, so `mkbrief` built a brief with no findings and the implementer ran a round "blind". Before dispatching, check that the findings file exists and that the brief contains a phrase from it (`grep -c`); `mkbrief` should fail when a findings path is given but missing.

## A long coordinator command hung silently for hours

**A command the coordinator ran itself had no watchdog.** A sync proof drove a headless browser that never finished one page. The process sat idle with almost no CPU for 2.5 h, while the coordinator waited for its completion notification, which never comes for a hang. `run-model` guards model runs, but the coordinator's own long commands (checks, syncs, proofs, captures, pipelines) were bare background shells, and the heartbeat rule "check that every log moved" was not enforced because no heartbeat ran. Run every such command through `bin/bgrun` (stall and timeout watchdog, kills the whole tree, exits 124 with the process tree in the log), and treat a silent long step as a defect of the tool: per-step progress lines and bounded waits that fail closed with the step named.

## A healthy check was killed twice as a stall

`bgrun` judged progress only by output. A test runner that prints a result only when a whole test file ends was silent for 45 minutes while it ran builds, so two healthy checks were killed. Progress now also counts any new working process in the run's tree; polling utilities (`sleep`, `date`, `ps`, ...) do not count, so a stuck wait loop still stalls. Self-tests cover both cases.

## A 3.7 h proof ran without one of its flags

The coordinator saved a long proof command in a file and ran it with `bash -c "$(cat file)"`. The last flag (`--accept-unproved visualSource=...`) had landed on a second line. The shell ran the proof without it, then tried the flag as a command (rc=127). The proof's substance passed, but its verdict was FAIL for the missing acceptance. Rule: before launching a saved command file, check that it is one line (`wc -l`), parse it with `bash -n`, and grep it for every flag you expect.

## A diagnosis brief burned 8 model runs as "bad output"

`mkbrief diag` asks for a JSON verdict, but `run-model run implement` required a `STATUS` line, so every model's valid diagnosis was rejected and the pool fell through to the last resort. `run-model` now accepts a `"verdict"` block for briefs named `*-diag-*`.

## Symlinked node_modules in a side worktree

To run a fix round beside a long proof, the coordinator symlinked the proof worktree's `node_modules` and acquisition folder into a new worktree. The implementer ran `npm ci` and a fresh acquisition there. This time npm replaced the symlink rather than emptying its target, and the acquisition replaced its symlink with a real folder, so the proof survived. Rule: give a side worktree its own `npm ci` and copies of its inputs, never symlinks into a worktree that is in use.

## A fallback implementer stops on its predecessor's partial work (2026-11-08)

`claude-sonnet` timed out after 80 minutes of correct partial work in a round whose brief demanded a clean site tree. `run-model` fell back to `codex-terra-c`, which saw the dirty tree, followed the brief literally and returned `STATUS: blocked` in 21 seconds. The round looked like a blocker but was an interruption. Fix candidate: when `run-model` falls back after a timeout or idle kill in the same worktree, prepend to the brief "a previous attempt in this round was interrupted: the uncommitted changes are its partial work; verify and continue". Until then, read `tried` in the JSON line before treating a short `blocked` as real, and write clean-tree rules as "sync-managed files" rather than "the whole tree".

## docker-reap removed another run's running container

On 2026-11-08 the reaper removed a running database container of another MaxxFactory run on the same machine: it was older than 2 h and no process referenced it by name (compose-managed containers are referenced by no process). "No owning process" does not mean "dead" for a running service container. Fix to make: reap only exited or never-started containers by default, or only containers whose name or compose project matches the current project; until then pass `--keep` with every other project's prefix.
- 2026-11-10: three accounts of the same Tier 3 model were cooled down as `waiting_input` in a row. The evidence was code in the model's own output (`question=(f"Approve this plan? ..."`, `agent_id: str, *, ...`, `x.mission_id,`): the input-prompt pattern matched anywhere in the last 2000 characters. `run-model` now calls a run `waiting_input` only when the last line is a prompt and not code, after 30 s of silence (adapter `waiting_patterns` to add a CLI's own prompts). A run cooled as `waiting_input` with code in its reason is a false positive: `run-model reset` the keys.
- 2026-11-10: a CLI was reported "not installed" only at run time, hours into the night: the user's shell had a function of that name wrapping a binary that had been removed. `run-model` runs the binary, never the shell, so `bin/harness discover` and `check` now test for a real executable on PATH and list the roster entries it makes unusable at setup.
- 2026-11-10: the coordinator's own account was used as an ordinary implementer and reviewer, which spends the quota the coordinator needs to stay alive. The coordinator account is now detected from the session (adapter `coordinator_env` + `account_env`), its models run last and only for cheap roles, and only while it keeps `coordinator_reserve`. Another login of the same CLI is a normal account and must not be held back.

## The owner's running app breaks after a full check on the project branch

Symptom: the app the owner uses (`next start` on a fixed port) serves HTML whose CSS and JS return 500; pages render unstyled and nothing reacts to clicks. Cause: the coordinator ran the full checks (which include `next build`) in the main checkout, the same directory the running server serves `.next` from; each build rewrote the chunk names under it (2026-11-10, broken for hours unnoticed). Fix: run project-branch checks in a dedicated detached worktree (`git worktree add --detach <wt> <branch>`, then `git checkout --detach <branch>` before each run), never in a checkout that serves a live app. After a merge that adds a startup migration or backfill, restart the owner's app only on purpose and watch its first startup: a strict backfill over old dev data can crash-loop the API.

## The reaper removed another project's container

Symptom: `docker-reap --apply` at a heartbeat removed a dev proxy container of an unrelated project on the same machine (2026-11-11). Cause: the reaper considered every container on the daemon. Fix: the reaper is scoped to the project (`--only` or state.json `docker_reap_only`) and only reports without a scope; running compose services and containers with a restart policy are never removed.

## wait-approval also returns on triage (2026-11-14)

Symptom: the coordinator read "wait-approval completed" as an approval and ran `pipeline merge` on a ticket in `triage` (5 rounds of failed checks, never reviewed). Cause: `wait-approval` wakes on an approval OR an attention line; the merge does not refuse a triage ticket. Rule: read the returned line; merge only `<ISSUE> r<n>` lines from approved.txt, never an `ATTENTION:`/triage line. Second cause in the same run: a CHECKS line ending in `| wc -l | grep -qx 0` always fails on macOS (BSD `wc` pads with spaces); use `| grep -c . | grep -qx 0`.

## A coordinator decision appended below the CHECKS line does not change the checks (2026-11-14)

Symptom: four rounds in a row "checks failed" within a minute on `--max-mb 10`, although a "Coordinator decision" appended to the ticket said the gate is 16. Cause: the pipeline runs the ticket's `CHECKS:` line verbatim; appended text only reaches the implementer. Rule: when a decision changes a gate, edit the `CHECKS:` line itself (and every place in the description that repeats it), then check `grep -n "^CHECKS" ticket.md`.

- 2026-11-15: a ticket CHECKS line with the full `npm test` (46 min alone) hits the pipeline's 60-minute check limit when three tickets test in parallel, and the timeout costs a round. Ticket CHECKS run the related suites; the full suite runs once per batch on the integration branch.

## An implementer that answers STATUS: blocked is counted as a finished round (2026-11-17)

Symptom: a ticket burns all 5 rounds in about 12 minutes with `CHANGED: none` each time; triage reports "no changes present in worktree". Cause: the ticket's `touches` omitted files its instructions required; the implementer correctly stopped with `STATUS: blocked`, and `bin/pipeline` treats any run with a STATUS line as ok, so it went to review, got "nothing implemented", and started the next fix round. Fix now: on every heartbeat grep `.maxxfactory/out/<ISSUE>-impl-*.md` for `STATUS: blocked`, read its NOTES, extend touches or decide, then `pipeline fix`. Follow-up for bin/pipeline: route `STATUS: blocked` to attention.txt instead of a fix round.

## Coordinator notes that narrow a ticket cost rounds (2026-11-17)
- Unblocking a ticket early (a coordinator decision) came with a note limiting runner edits to one write; the ticket's acceptance needed a second runner step. The implementer returned STATUS: blocked twice.
- Async conversion of a shared helper has callers outside `touches`; the implementer was blocked for four rounds before the coordinator saw it (rounds took 1-2 minutes each).
- Rule: before starting a ticket that makes a function async, grep its callers and add them to `touches`. Before adding a "keep edits minimal" note, re-read the acceptance. Scan `<ISSUE>-impl-<n>.md` for `STATUS: blocked` on every wake-up, not only at heartbeats.
- 2026-11-17 (round 6): a rebase brought in a new devDependency (@playwright/test, from another merged ticket) but `rebase-wt` does not reinstall, so `tsc` failed on files the ticket never touched. After merging a ticket that changes package.json, run `npm ci` in every in-flight worktree (or have rebase-wt do it when package-lock.json changed).
- 2026-11-17 (rounds 8-9): a fix brief listing 3-4 independent items got "partial" returns in about 2 minutes with every item listed as outstanding. When a ticket is past round 6, give one focused item per round (the correctness bug first, then each missing test), each with its own acceptance line.

## A blocked round with no changes still went to checks and review (2026-11-17)
Symptom: `ATTENTION: ... stuck: bin/review exit 3` after round 1; the worktree held only reviewer junk. The implementer had answered `STATUS: blocked, CHANGED: none` (it needed two files outside its touches), yet the pipeline ran the checks and a review on the empty diff; the reviewer started a local server and the tree restore failed.
Fix in the moment: read `<ISSUE>-impl-<n>.md` first. When the round is blocked on a scope question, widen the touches (decision), remove the junk under `.tmp/`, and `pipeline fix <ISSUE> <coordinator findings>`.
Since 2026-11-20 the pipeline routes `STATUS: blocked` to triage before any check or review.

## Orphaned check runs hang for hours (2026-11-20)
Symptom: `pipeline status` showed 7 tickets stuck in `checks` for up to 6 h; no `.check` file had been written for an hour; check and `pytest -n 4` processes at 0% CPU, all children of a dead check runner. The pipeline's `check_timeout_minutes` (60) never fired, because the runner holding the timer had died (machine load above 300 earlier that day). Effect: no check could finish, the machine stayed loaded, and leaked dev-server processes from merged worktrees added up (13 stopped by hand).
What the runtime does now: `pipeline run` stops a check that wrote nothing for `check_silence_minutes` (25) on each tick, whoever started it, and reaps every process whose working directory is the ticket's worktree before a rerun; `finish` reaps the worktree's processes before removing it (`lib.reap_worktree`).

## Rounds that could not succeed still paid checks and a review (2026-11-20)
Symptom: tickets came back `STATUS: blocked` or with an empty diff, and each still ran a full check and a review (about an hour) to learn nothing; ten full suites (unit, build, end-to-end, 25 min each) ran at once and unrelated tests timed out, sending tickets to triage for failures that were not theirs; other projects' check jobs on the same machine filled this project's `max_jobs`; most triages at round 5 were settled with "one more round"; later reviews raised new findings on code earlier rounds had passed.
What the runtime does now:
- `STATUS: blocked` goes to triage at once; a round that changed nothing is run again one tier up, then goes to triage.
- Two-level checks (`checks_fast` in state.json or `CHECKS_FAST:` in the ticket): fast checks each round, the full suite once after the review approves (stage `final`, `max_full_jobs` at a time).
- Check slots count this project's jobs only.
- Past `max_rounds`, a review with fewer findings than the previous one goes on by itself, up to `max_rounds_hard`.
- The review brief lists what the round was asked to fix: later rounds verify those first and block only on regressions, real defects and unmet acceptance criteria.
- Opt-in: `auto_start` (queued tickets whose blockers are merged and whose `Touches` do not overlap start alone) and `auto_merge` (approved tickets are merged by the loop).

## Old worktrees pile up (2026-11-20)

Symptom: worktrees of merged tickets, of tickets dropped from the plan and of tickets never started stayed on disk for days, with their branches. Each one costs disk, indexing and dependency installs, keeps servers alive, and a session resumed later can start editing a worktree no ticket owns.

What the runtime does now: `pipeline run` runs the worktree garbage collection every `gc_minutes` (60), and `/maxxfactory-continue` runs `bin/gc` first. Removed: worktrees of done tickets (leftover work saved as a patch in `.maxxfactory/gc/`), worktrees with no change and no commit for 24 h, and `maxxfactory/*` branches without a worktree. A worktree that holds work but is not in flight is never deleted: it is reported as an orphan and the coordinator decides at the next heartbeat.

## 2026-11-21: environment gaps sent good rounds to triage

- A fast check that runs `npm` directly does not load the project `.env`; a `just` recipe does. Write fast checks that need the environment as `set -a && . ./.env && set +a && ...`.
- A worktree created by `auto_start` has no `.env` (it is gitignored). Until the pipeline copies it by itself, the project `setup` step must copy it (`cp -n <repo>/.env .env`). An implementer without it writes its own from `.env.example`.
- `pipeline fix` on a ticket that was on hold does not rebase first: the implementer then works on a stale tree and reports itself blocked on files another ticket already changed. Run `rebase-wt` before dispatching such a round.
- An empty round after an environment failure is correct, not a stall: reset `round`, clear `tree`/`empty_retry`, and send the ticket back to checks.
- Two full suites at once on 16 cores (load 37-41) fail browser and container tests that pass alone. Keep `max_full_jobs` at 1 on one machine, and rerun the failing tests alone before sending an approved ticket back. Since 2026-12-17 no full suite runs per ticket at all (see "Runs take hours per ticket"); the release gate shards one suite under a load cap.
- Test runs rewrite tracked screenshots of other tickets and add `.next-dev-smoke` entries to `web/tsconfig.json`: restore them before a merge.

## QA run killed by the coordinator's own PLAN.md edits (2026-11-21)
Symptom: a 4-hour full QA ended with 9 suites "report missing"; the log shows "Dirty site refused". Cause: the QA read the site from the coordinator checkout, and `bin/decision add` rewrote PLAN.md there mid-run; the QA refuses a dirty site. Rule: long QA runs read a detached worktree frozen at a commit (`git worktree add --detach <wt>/qa HEAD`), never the checkout where the coordinator writes PLAN.md, decisions or notes.

## A run that looked alive and was waiting for nothing (2026-11-22)
Symptom: the owner asks "are we done?" and gets a long status with a table; hours later nothing has moved and the ETA is still two hours away. Three causes, each fixed in the runtime:
- The coordinator resumed through `/maxxfactory-continue`, which told it to read the run rulebook as a file. A compaction dropped it: no bars, no tick, no heartbeat from then on. Rule: the rulebook is loaded by invoking the `maxxfactory-run` skill, and invoked again after every compaction.
- The last ticket was held by the coordinator (stage `hold`), so the pipeline had nothing to approve and `wait-approval` could never return; the two tickets behind it needed the owner (a DNS switch), which no file recorded. Rule: `owner_wait` in state.json names every ticket that waits on the owner; `wait-approval` ends on DONE, WAITING ON OWNER, STUCK, and every 10 minutes.
- The held ticket had no `est`, so its ETA was "now + 141 min" at every reading. Rule: `bin/eta` prints the `RUN:` verdict first, shows a date only while the run moves, marks a date that rests on an unestimated held ticket as a guess, and leaves owner work out of it.

## Parity suites read a dist/ the site tests were rebuilding (2026-11-22)
Symptom: a final QA run had landing visual captures fail with `net::ERR_HTTP_RESPONSE_CODE_FAILURE` on pages that exist; dist/*.html timestamps were newer than the build step. Cause: the site's `npm test` ran in the background in the same worktree and rebuilt dist/ while parity:visual served it. Also: running the parity suites by hand without `PARITY_BASE=http://localhost:$SERVE_PORT` made them hit whatever listened on the default port 4321 (the test suite's server). Rule: run site tests in their own detached worktree, never beside parity suites on the same dist; always export PARITY_BASE with SERVE_PORT, as the QA runner does.

## A night lost to a login, a permission and two manual steps (2026-11-22)
Symptom: the coordinator's Claude login ended in the middle of the night; after the resume, the run waited until morning on `gh workflow run publish.yml`, which the permission system refused, and on a DNS switch planned as an owner click although a Cloudflare tool was connected.
Causes: nothing read the login's end date (`claude auth status` reports it); the permission template forbade pre-allowing a publish, so the one outward action of the plan needed a human; the plan listed manual steps without first checking what a CLI, an MCP tool or an API could do.
Rules:
- `bin/harness logins` before a run and on every resume; a login that ends before the run does is renewed first. The pipeline alerts 12 hours ahead.
- Every outward action is a row of the plan's `Pre-authorized actions`, approved once and pre-allowed with `bin/permit`; the owner types `! bin/permit apply` (an agent cannot write its own settings).
- `bin/access scan` before any prerequisite is asked: ask for access, not for clicks.

## New worktrees appear in a folder nobody chose; Spotlight indexes hundreds of thousands of files there (2026-11-22)
Symptom: `bin/eta` shows `SPOTLIGHT: <a folder outside the code folder> indexed (400000 items)` although the folder that holds the repo is excluded; `git worktree list` shows every ticket worktree under the home directory, named after a directory the repo no longer has. Cause: state.json recorded `worktrees_dir` as an absolute path at setup; the repo was later moved and renamed, the path stayed, and every new worktree went to the old place. The folder had been given a `.noindex` suffix, which did not stop the indexing.
What the runtime does now: the worktrees directory is always `<repo>-wt`, next to the repo, derived from where the repo is (`lib.worktrees_dir`); a `worktrees_dir` in an older state.json is ignored for new worktrees, its in-flight tickets finish where they are and `bin/gc` still collects them. `bin/pipeline wt <name>` is the one way to create a worktree by hand, and `pipeline start` refuses one outside the directory. `bin/spotlight check` checks the parent folder of the repo (one exclusion covers the repo, its worktrees and their neighbours) and is a step of init, plan, plan-more, run and continue.
Moving worktrees that are in flight: stop the pipeline and every process running in them first, move the directory, `git worktree repair <each path>`, rewrite the `wt` of each `inflight` entry with `bin/state`, then start the pipeline again.

## The runtime's own repo carried the name of the project a lesson came from (2026-11-22)
Symptom: lesson headings named a project. Cause: nothing checked what an update of the runtime writes. Rule: the runtime is changed only through `/maxxfactory-update` (general rules, conflict check with the rules in place, the owner decides contradictions), and `bin/leak check` refuses identities, home paths, e-mails, tracker identifiers and the owner's private terms in the pending change.

## A failure mail from CI after every merged ticket; CI minutes spent on a draft PR (2026-11-22)
Symptom: the owner receives "CI: All jobs have failed" mails every few minutes during a run; `gh run list` shows one `pull_request` run per push of the project branch, each several minutes long, on a PR that is a draft. Cause: the PR was opened as a draft as the rule says, but a draft PR still triggers `pull_request` workflows on every push, and the run pushes once per ticket; nothing read the workflows before the first push.
What the runtime does now: the workflows are read at planning and before the first push, and one that would run on the project branch or a draft PR is changed first, with the owner's agreement (jobs carry `if: github.event.pull_request.draft == false` and the trigger lists `ready_for_review`; push triggers name the branches that deploy). `bin/ci check` (setup, heartbeat, resume, and the pipeline's hourly housekeeping, which raises a CRITICAL alert) finds a PR that is not a draft or a run that started on the last push; the answer is `push` false until it is fixed. CI runs once, when the PR is marked ready to merge (`pr_ready`).

## Every ticket in flight blocked on a file request and the run stood still for hours (2026-11-23)
Symptom: `pipeline.log` shows `implementer BLOCKED -> coordinator` for ticket after ticket (a file outside `Touches`: a caller, a shared type, a config), each answered within a minute, then four of them and two `APPROVED` tickets with no answer for 4 h 20; the loop logs only its hourly `gc` lines; the ETA slips by the same hours. Cause: the stop itself was right (it keeps two tickets in flight off one file), but only the coordinator session could answer it, and that session was silent (out of quota until its window reset, compacting, or its turn ended). Nothing told the owner, and the loop could not settle the simplest case by itself. A first fix that let implementers edit outside `Touches` unasked was withdrawn the same day: it removes the collision check.
What the runtime does now: a blocked implementer names the files on a `NEEDS:` line; `bin/pipeline` grants them in the same tick when no other ticket in flight claims them (its `Touches` and the files it really changed) and none is reserved (`.maxxfactory/`, `pipeline.reserved_paths`, the ticket's `Do not touch:` line), widens the ticket's `Touches`, and starts the next round; `max_grants` (3) per ticket. Anything else goes to triage as before. Triage, stuck or approved tickets unanswered for `attention_minutes` (20) raise the CRITICAL alert `coordinator_silent`. `auto_start` also counts the files an in-flight ticket really changed.
Running projects: nothing to do for the grants. Set `pipeline.reserved_paths` to what the project reserves, turn `pipeline.auto_merge` on when merges are routine, and drop a project rule that lets implementers edit outside `Touches` unasked.

## Project directories and ticket branches carried the runtime's former name (2026-11-23)
Older scripts hardcoded different project directory and ticket branch names. Shared helpers now resolve project state and reuse ticket branches during migration. Idle state moves to `.maxxfactory/` with a link for existing paths.
Running projects: nothing is required. `/maxxfactory-continue` runs `bin/state migrate` before it restarts the clock.

## A change of a few hundred lines got the process of a multi-day project (2026-11-25)
Symptom: a small change to an existing project (about 400 changed lines, most of them mechanical: data files moved, one-line test repoints) is planned as a new milestone. The intake asks 15 questions, the draft has 9 tickets in 6 serial stages, the pre-mortem and the plan review take 30 minutes and come back with exactly 10 reasons and 15 findings, folding them makes 13 tickets, and the ETA is two days away. Asked to go faster, the planner offers to write the change itself in two hours, outside every rule of the runtime.
Cause: one process weight for every size of work, and nothing that sized the work before choosing it. In detail: (1) no lane: the lightest path still had a plan review, then a second plan review per ticket of the same text; (2) the intake asked what the project's own files already answered; (3) reviewers were sent to find, in 30 minutes of reading, failures that deleting the files and running the checks shows in five; (4) reviews had no fence: the prompts asked for "5 to 12" then "at most 10" reasons, every reason became scope, and no finding said whether a KPI depended on it; (5) the 400-line cap counted data files and deletions, and the fan-out rule (contract ticket, Tier 1 reference ticket) applied to a mechanical repoint, which cut one hour of work into five tickets; (6) every ticket of a chain waited for the review and merge of the one before, and every worktree ran a full install; (7) the strongest models were held back from planning, the one phase where a wrong call costs every later hour.
What the runtime does now: `bin/milestone add --dry-run` sizes the work first (`lib.spec_lane`) and prints the lane with the ETA of every lane the spec could take: Express (at most 600 non-mechanical lines, no risk flag: one ticket, one worktree, a Tier 1 implementer, two Tier 1 reviewers of two vendors on the final diff in parallel, no pre-mortem, no plan review), Standard (at most 5 tickets: plan review only), Full (the rest, any risk flag, or a spec that declares no `risk`). Risk flags (auth, secrets, data migration, payments, an irreversible outward action) are declared, also searched for in the spec text, and force Full unless cleared with a reason. A review, and an Express approval, is refused before the spec holds a `rehearsal` (what was run, what happened); reviewers receive it with the lane and the size. No prompt asks for a number of reasons; every reason and finding carries a class, and only `kpi-blocking` ones are folded in, with the cheapest guardrail that works; the rest is parked as ideas. Mechanical lines and mechanical tickets are outside the size caps, and the fan-out rule covers non-mechanical patterns only. The ticket files are written at approval and `bin/review` skips the plan review of a file unchanged since its milestone's review. A ticket starts on a snapshot of its one unmerged blocker as soon as that blocker's checks pass (`pipeline wt --on`, `auto_start`), and is approved only after the blocker is merged and the snapshot dropped: nothing unreviewed reaches the project branch. New worktrees get `node_modules` as a copy-on-write clone when the lockfiles match. Planning (the planner session, pre-mortems, plan reviews, milestone reviews) is Tier 0 first, with Tier 1 as the logged backup; the intake asks only what changes the plan and states the rest as one `Assumed:` line.
Decisions recorded with this change: "Tier 0 is never automatic" now holds outside the plan roles only; "Tier 1 never implements, and reviews ticket code only as a backup" now holds outside the Express lane only; with stacked starts, the review of a ticket no longer waits for the merge of its blocker, while approval and merge still do.
Running projects: nothing is required. A roster written before this date lists the plan roles as Tier 1: Tier 0 is put in front of it by the code; `"plan_tier0": false` in `models.json` keeps planning on Tier 1. A spec without `risk` stays on the Full lane. `pipeline.stack: false` turns stacked starts off; a `setup` command may skip its install when `MAXXFACTORY_DEPS_CLONED=1`. A Tier 1 entry flagged `no_implement` is never an Express implementer: clear the flag on the entries that may write Express changes.

## Tickets waited for a reset while credits already paid for sat unused (2026-11-25)
Symptom: every Tier 2 model is out of subscription quota, tickets wait hours for a reset, and two accounts hold extra credits that would run them now. Cause: the rule "never pay for more" made no difference between buying credits and using credits the owner already holds.
What the runtime does now: `bin/harness credits <cli> <account> on --source "<the owner's words>" [--until DATE]` declares an account with extra credits (models.json `extra_credits`). For ticket implementation, fixes and code reviews only (Express tickets included), a model out of quota on such an account is drawn after every healthy model of the role (for a review, after the Tier 1 backup). Each run prints `run-model: extra credits: ...` and is recorded in state.json `credit_runs`. A run that still answers "quota" marks the cooldown `credits_failed` and the model waits for its reset. Planning roles never use credits; a project's `exclude` and an owner's `account_caps` still apply. The runtime still never buys or switches on anything.
Running projects: nothing to do; the declaration is per machine. An account a project excludes stays excluded there.

## A big plan ran every small ticket through the full ticket process (2026-11-25)
Symptom: a plan that needs its pre-mortem (one ticket deploys, another touches the login) also holds a chain of eight small tickets; each waits a stage for the one before, so the plan has six stages for an afternoon of work. Cause: the lane was chosen for the plan as a whole; one risky ticket put every ticket on the slowest path.
What the runtime does now: `lib.express_parts` finds, inside a Standard or Full plan, the groups of tickets that are safe for Express: linked by `blocked_by`, one milestone, each sized in `lines` or mechanical, no risk flag on any of them (declared on the ticket or found in its text), at most 600 non-mechanical lines together, and no dependency cycle once merged. `bin/milestone add --dry-run` and `bin/milestone parts <file>` list them and say what each other ticket lacks. They apply only when the spec says `"express_parts"` (or `parts --apply` on a new project's `tickets.json`): each part becomes one ticket `xp-<first slug>`, marked express in state.json `lanes`, and the plan's reviewers are told to object to an unsafe part. A plan that declares no `risk`, or a flag that no ticket carries, has no part. On the plan of the symptom: 9 tickets in 6 stages became 2 tickets in 2 stages.
Running projects: nothing to do. Tickets already created are not regrouped.

## The ETA gained a day every day, and some updates did not show it at all (2026-11-29)
Symptom: on a project of about 300 tickets the date moved 116 hours in 122 hours of real time; the hours left stayed between 15 and 45 for five days. The owner had to ask for the date, then was told it had "slipped". Asked to go faster, the coordinator found, within minutes, four tickets it could have split a day earlier. Five tickets sat in a `hold` stage for one to two days with estimates of a few hours.
Cause: (1) a ticket's duration was the coordinator's estimate, and estimates sat at the median: the median ticket took 87 minutes, the mean 312 (5.6 rounds on average, some past 25), and a schedule that adds medians is short by the whole tail; (2) the estimate of a ticket in flight was set again at every round, so its countdown restarted; (3) a held ticket with an old estimate counted for 15% of it, for days; (4) nothing compared the date with its own past, so a date that never converged was printed like one that did; (5) showing the ETA, and looking for speed, were sentences in a skill.
What the runtime does now: `bin/eta` never counts a ticket for less than the project measured (`lib.ticket_history`, from the pipeline log: a queued ticket at the mean per size unit, a ticket in flight at the mean of what was left to those that ran longer); `est` can only add time. Every reading is compared with the readings of the last 6 to 48 hours: from 0.15 hours of movement per hour the date shown is stretched by that rate and the schedule's own date is printed beside it; from 0.8 the line reads `no credible ETA` and a REPLAN line names what feeds it (tickets past round 5, tickets added, tickets held). A ticket outside the clock whose estimate is over 6 hours old makes the date a guess. `ACCELERATE:` lines name what would shorten the run now with the command for each, and `ASK OWNER:` lines the decisions that are the owner's. `bin/eta-guard` (a Stop hook, installed with the owner's consent) sends back any message without the bars while a run is active. New projects start with `auto_merge` and `auto_start` on. A project can also take the `max` tier profile (state.json `tier_profile`): Tier 1 implements, fixes and reviews.
Running projects: the first reading after this change moves the date once (measured durations); the track record starts from that reading. `bin/eta-guard install` once per machine. Nothing else.

## Even the Express lane handed a small change back and forth (2026-11-29)
Symptom: a change small enough for Express still went through review rounds until two reviewers approved, each round a new hand-off.
What the runtime does now: the Direct lane, never computed and only at the owner's request (`"lane": "direct"` with `"lane_why"`, refused under a risk flag). One Tier 1 model implements; one Tier 1 reviewer of another vendor reads the diff once; the same implementer applies the findings; that fix is not reviewed again and the full checks decide (a failure is a fix round, then the checks again). Implementer and reviewer are still two models. It trades the second look for speed, so it fits changes the checks cover.
Running projects: nothing to do.

## A new coordinator session knew less than the one it replaced (2026-11-29)
Symptom: the coordinator changes in the middle of a run (the session is close to the end of its context, or the owner moves the run to another account or model). The next session resumes from state.json and Linear, finds a ticket in `hold` or in triage, and cannot tell what it was waiting for; an approved ticket sits unmerged and commits sit unpushed.
Cause: resuming was built for a session that died (`/maxxfactory-continue` rebuilds what it can from disk). Nothing covered a session that leaves on purpose and still holds the context: the handoff comment was free text, and no script checked that the run could be taken over.
What the runtime does now: `/maxxfactory-handoff`. `bin/handoff check` prints one `BLOCK` line per gap: a pending decision, a git operation in progress, an approved ticket not merged while `auto_merge` is off, commits not pushed while `push` is on, a ticket in triage, stuck or driven by hand, uncommitted changes in the main checkout, a worktree with work and no ticket. The first four are fixed, never carried. The others are settled, or carried with `--carry <KEY> "<text>"`: the text goes into the prompt under "Carried over". `bin/handoff prompt` refuses while a `BLOCK` is left, asks for the url of the Linear handoff comment, writes `.maxxfactory/handoff.md`, records `handoff` in state.json and prints the prompt for the next session, which starts with `/maxxfactory-continue` (its step 4 reads `bin/handoff show`). The clock is not stopped and no run is killed; the script itself merges, pushes and removes nothing. After the prompt the leaving coordinator stops acting.
Running projects: nothing to do. `bin/permit check` lists the new script once; apply it with the owner's consent.

## Tickets added during a run sat outside every milestone (2026-11-29)
Symptom: tickets added after the plan (a follow-up the coordinator cut from a review, an issue the owner created by hand in Linear) appear under "(no milestone)" or not at all: no bar shows them, no KPI covers them, and the milestone they really belong to reads 100% while work for it is still open.
Cause: only `bin/milestone add` filed its tickets. A ticket put in the queue by hand, or created in Linear, had no milestone and nothing said so; `bin/linear import` accepted a ticket without one.
What the runtime does now: every ticket joins the milestone it serves best (the outcome first, then its blockers and files), or a new milestone when none fits. `bin/linear import` refuses a ticket without `milestone` in a file that has milestones. `bin/milestone unfiled [--from-linear]` lists the open tickets in no milestone, and the issues created by hand in the Linear project, each with the milestones ranked for it (exit 1 if any). `bin/milestone file <ISSUE> --into <id> --by --source` files one: decision, Linear move, state, schedule; without `--into` it prints the ranking and changes nothing. `bin/eta` prints a `REPLAN:` line while a ticket is loose. A plan without any milestone stays one implicit milestone, as before. Starting a loose ticket is not refused: a running project must not stall on it.
Running projects: `bin/milestone unfiled --from-linear` once, then file what it lists.

## The bars said "no credible ETA" on every line, and nothing said which tickets could go faster (2026-11-29)
Symptom: on a run whose date kept moving, every milestone bar and the total carried the same sentence ("no credible ETA: the schedule says ..., but that date moved +21 h in the last 12 h") in place of a date. The owner had no date, no view of how the remaining tickets would be run, and no proposal to speed them up unless they asked. In the plan, the lane was chosen for the spec as a whole, so a plan with one risky ticket ran every small safe ticket through review rounds.
Cause: (1) past a movement of 0.8 hours per hour the date was withheld, and the reason was repeated on each bar; (2) the lane was a property of a spec, a ticket had one only inside an Express part or a Direct or Express spec, and nothing counted lanes per milestone; (3) the acceleration lines were printed, and a message could still show the bars and propose nothing.
What the runtime does now: `bin/eta` always prints one date in one format. Under 0.8 the schedule is stretched by its rate of movement, as before; from 0.8 the date is forecast from what the run finished over the same hours (tickets left / tickets done per hour; nothing done: five times the schedule), with a wider margin; the movement and its causes are one `REPLAN:` line. Each open milestone's bar ends with `left: N direct, N express, N full`. `lib.ticket_lane` gives every ticket of a Standard or Full plan its own lane: direct (no risk flag, at most 150 non-mechanical lines and 3 touched paths, or mechanical), express (no risk flag, sized, bigger), full (a risk flag on the ticket, a plan without `risk`, or no `lines`). `bin/milestone add --dry-run` and `bin/milestone lanes <file>` print the list with the reason for each; the PLAN.md section and the reviewers get it (an unsafe lane is a major finding); approval and `seed` record it in state.json `lanes`. A ticket may raise its lane, or lower it with a reason, never past a risk flag or a missing size; `"ticket_lanes": "off"` keeps a plan on full. `bin/milestone lanes` lists queued tickets whose plan file gives a faster lane, `--apply` records them as a decision, and `bin/eta` prints an `ACCELERATE:` line for them and for queued tickets with no size. `bin/eta-guard` sends back a message that shows the bars and holds no "Optimizations" section and no ACCELERATE line.
Decisions recorded with this change: "no date past 0.8 hours per hour" is replaced by a forecast from the measured rate; "the Direct lane is never computed" now holds for a whole spec only, a single small ticket without a risk flag takes it by rule.
Running projects: nothing is required. Tickets already created keep their lane; `bin/milestone lanes` lists those that could change. Tickets planned without `lines` stay on full until sized. More tickets on Direct and Express means more Tier 1 quota: watch `bin/run-model pool express_implement`.

## Keys present in `.env` were reported missing (2026-12-02)
Symptom: when a plan started, the agent told the owner that `LINEAR_API_KEY` or a deployment protection bypass token did not exist, while both were in the project's `.env`.
Cause: the agent checked only its process environment (`echo $NAME`, or the "is not set" error of `bin/linear`). `bin/access scan` listed the `.env` names, but nothing made the agent read them before asking. The scripts read the environment and `linear_key_file`, never `.env`.
What the runtime does now: `bin/access env NAME...` says where each variable is found (the environment, `linear_key_file`, the project's `.env`, then the main checkout's `.env` from a worktree), never prints a value, and exits 1 only when one is missing, with every place it checked. `bin/linear`, `bin/milestone` and `bin/pipeline` resolve `LINEAR_API_KEY` the same way (`maxxfactory_lib.env_lookup`). The init, plan, plan-more, run and continue skills call a variable missing only after `bin/access env` says so.
Running projects: nothing is required.

## A run could only live on the machine that started it (2026-12-03)
Symptom: an owner wanted runs to go on while their laptop slept, on a Linux server reached over SSH, and to bring a run back to the laptop later. Nothing set a server up, OAuth logins of the coding CLIs could not be carried over (macOS keeps some in the Keychain; a copied OAuth file is refreshed on one machine and logs the other out), every recorded path named the laptop's home, Antigravity does not run on a headless server, and nothing kept two machines from driving the same project's pipeline.
Cause: the runtime assumed one machine per owner.
What the runtime does now: `bin/remote` drives a server from the owner's machine: `add`, `setup` (packages on Debian or Ubuntu, a run account that is never root, the roster's CLIs from the adapters' `install` recipes, a copy of maxxfactory, the roster imported with home paths rewritten, key files of the config directory, login files that hold only API keys (adapters with `login_copy`), Claude Code settings, CLAUDE.md and user MCP servers, the git identity; `--harden` for SSH keys only and security updates), `login` (fresh logins there, a device code where the CLI has one: adapter `login_headless`; `bin/harness logins --fix`), `doctor`, `env` (the clipboard here to `.env` there), `attach` (tmux). A project's run belongs to one machine (state.json `run_host`, `bin/state host`): `pipeline run` takes it when nobody holds it, and run, start, fix, retry and merge exit 2 on another machine. `bin/remote move <repo> --to <machine>|local` stops the run (`bin/bgrun stop`, the coordinator's tmux session), releases the lock to the target, copies the repo, `.maxxfactory` and `<repo>-wt` (not `node_modules` or `.venv`), repairs the worktrees, rewrites home paths and runs the project's `setup` there; `bin/remote start` starts the coordinator there. `harness init --import` rewrites home paths. Google models may run through the Gemini CLI as well as Antigravity (`VENDOR_CLIS`), and adapters marked `desktop_only` are skipped on a server.
Decisions recorded with this change: "the vendor-to-CLI rule keeps Google models off the Gemini CLI" is replaced: the Gemini CLI is Google's own CLI. OAuth logins are always made fresh on each machine; only files that hold API keys are copied.
Running projects: nothing is required. A project without `run_host` is taken by the machine whose pipeline runs next.

## Moving a run to a server: a false "tracker not set up", silent steps, a stale copy of the runtime (2026-12-04)
Symptom: an owner asked a coordinator to continue a project on their server. The session did not use `bin/remote` at first: it logged in as root, found an empty home, concluded that nothing was installed and asked the owner what to do. `remote doctor` then listed the tracker client (`bin/linear`) as "not set up there, by hand", next to the deploy CLIs, while the key file was already on the server. The agent compared the maxxfactory copy there with the one here file by file and copied two files by hand. `remote login`, `remote doctor` and `remote move` printed nothing for 30 seconds to several minutes (a repo of several GB with its worktrees) and looked hung; a login run was interrupted for that reason.
Cause: no skill named `bin/remote` for the request "continue on the server". `bin/access scan` checks the tracker with `bin/linear teams`, whose key comes from the project (`linear_key_file` of state.json, or the project's `.env`): doctor ran it outside any project on both machines and compared the two answers. Nothing kept the copy of the runtime on the server in step with the checkout that drives it. The long steps (the two scans, rsync) had no line before them.
What the runtime does now: `/maxxfactory-continue` step 0 sends that request through `bin/remote where`, `doctor --repo`, `move`, `start`, as the run account. `remote doctor [--repo PATH]` runs the scans in the project (default: the project of the working directory) and in its copy there; a check that depends on the project (`PROJECT_CHECKS`) is a gap only when that copy fails it, and outside a project or before the move it says so instead of reporting a gap. Doctor prints the files of the maxxfactory copy there that differ from here; `remote move` to a server and `remote start` copy the checkout there first. `login`, `doctor` and `move` print a line before each silent step, `login` a last line when it is done. The move copied about 15 GB for a repo whose git history is under 3 GB: build output of a web framework (one worktree held 5 GB of it under a second name) and tool caches went along. `NO_COPY` now names those directories as well as the installed dependencies, a project adds its own rsync patterns in state.json `pipeline.move_exclude`, and the move prints what it leaves out; nothing left out is deleted on either machine.
Running projects: nothing is required.

## After a move: the arrival crashed on a file, old job records counted as running jobs, a check tool was missing (2026-12-04)
Symptom: `remote move` copied everything, then `_arrive` stopped on the server with `NotADirectoryError`: the project's `setup` was started in a marker file that sits next to the worktrees, so it never ran in the worktrees. `remote where` then said "running: 6 bgrun job(s)" on a server where nothing ran. The project's checks start a task runner that was not installed there, and nothing said so before the run started.
Cause: `_arrive` took every entry of `<repo>-wt` for a worktree. `bgrun ls` printed the recorded status of each job record and `bgrun stop` signalled the recorded pid, with its process group, whenever any process held that pid: records copied from another machine, and records weeks old whose pid was reused, counted as jobs and could be killed as jobs. Doctor compared the machines, never what the project's own commands need.
What the runtime does now: `_arrive` runs `setup` in directories only. A job record counts only when it says `running`, was written on this machine (new records carry `host`), its pid is alive and that process did not start after the record: `bgrun stop` signals nothing else, `bgrun ls` prints `stale` for the rest. `remote doctor --repo` lists the programs that the project's `checks` and `pipeline.setup` start and exits 1 when one is not installed there. The first `remote start` in a folder also sat on Claude Code's question about trusting that folder, with nobody there to answer: `remote start` now looks for the question for a few seconds and prints `WAITING` with the command to answer it. The coordinator there also asked for permission on commands that never ask on the owner's machine: the owner's `claude` is a shell function of `~/.zshrc` that adds the full-access flags, and `remote start` ran the bare `claude` in a login shell that does not read `~/.zshrc`. The runtime must work without anyone's shell setup: every adapter now names its full-access flags and variables once (`full_access`), `run` must contain them (self-test), and `remote start` builds the coordinator's command from them (`command claude ...`, in `zsh -lic`). The Gemini adapter ran with `--yolo` only: it now also trusts the workspace and turns the sandbox off, like the others. A session started before this: `bin/remote stop <repo>`, then `bin/remote start <repo>`.
Running projects: nothing is required. A project whose arrival failed this way: run `bin/remote _arrive <repo>` again on the target (it is repeatable).

## The server path assumed one owner's setup, and a server was never proposed (2026-12-04)
Symptom: `bin/remote` worked on the machine it was written on and nowhere else by construction. It made zsh the shell of the run account, and changed the shell of an account that already existed; it started the coordinator with `zsh` by name; it wrote `/home/<name>` wherever it needed the account's home; it added the account to a `docker` group whether or not there was one. An owner who never read the README did not know a server was possible: init set one up "only when the owner asks".
Cause: the first version was written against one server and one shell configuration, and tested only there.
What the runtime does now: the home of the run account is read from the server (`remote_home`), in the root script and in every path rewritten for it. A new run account gets the owner's shell when it is zsh or bash, else bash; an account that exists keeps its shell and its home. The coordinator starts in the account's own login shell (`$SHELL`). The docker group is joined only when it exists; the profile lines go to the files of both shells. `/maxxfactory-init` step 12c proposes a server once: `bin/remote status` says `not asked` (exit 3) until the owner answers, and the answer is recorded by `bin/remote add <ssh-alias>` or `bin/remote none`.
Running projects: nothing is required. A server already set up keeps its account, shell and home.

## A moved project had no git, and tracked files were missing (2026-12-04)
Symptom: after `remote move`, every git command failed in a project on the server. The coordinator rebuilt the repository by hand from the hosting service and registered each worktree again; a ticket branch with commits that were not pushed would have been lost. In the same move about 50 tracked files were missing, all under directories named `dist`.
Cause: the project's repo was itself a linked worktree of a repository in another directory. The move copied the repo and `<repo>-wt`, never that repository, so every `.git` file named a path of the other machine and `git worktree repair` had nothing to repair against. The project's `pipeline.move_exclude` listed `dist` to leave build output out, and an rsync pattern matches every directory of that name, tracked or not.
What the runtime does now: `remote move` finds the repository a repo is a linked worktree of before it stops anything, and refuses a layout it cannot carry (a bare repository, or one outside the home). It adds to that repository on the target (created empty when there is none) every object, the branches of the project (the checked out ones, the project branch, the tickets in flight, queued or blocked) and the records of its worktrees; nothing else there is replaced, since other projects may share it. On arrival both ends of each worktree link are written for the new machine. After the copy, the files git tracks under a name that is left out (`NO_COPY` or `move_exclude`) are sent as well. A test moves such a project to a second home and back through a fake `ssh` and `rsync`. The original pre-transfer cleanup was replaced on 2026-12-21 by read-only worktree selection.
Running projects: nothing is required. A project repaired by hand after such a move keeps working.

## A worktree that could not be removed, a lost log, a file granted twice (2026-12-04)
Symptom, three cases from one long run. (1) `finish` failed with "Permission denied" after the ticket was already on the project branch: a build had left read-only directories in the worktree, and in another case a test had set the immutable flag on a fixture ("Operation not permitted"); the directory stayed and the owner's own `rm -rf` failed too. (2) A full check went silent and was started again: the new run began by deleting the log of the old one, so nobody could tell which test file had hung. (3) The loop granted a blocked implementer a file that another ticket in flight named in its `Touches` line; both tickets then edited it.
Cause: (1) removal assumed the owner can delete everything a tool wrote; `git worktree remove` also takes the worktree out of git before it deletes the files, so a second attempt said "not a working tree". (2) The restart removed the `.final` file to start clean. (3) The file sat under a directory named `test`, and paths that look like shared tests or docs are left out of what a ticket claims, so that tickets may add tests side by side; a source file that a ticket names itself fell in the same exception.
What the runtime does now: (1) `lib.remove_worktree` (used by `finish`, `gc` and the review worktrees) tries again after `make_removable` (write access back on every directory, the immutable flag cleared on macOS), and deletes what is left when git has already forgotten the worktree. (2) The log of a dead full check is kept as `<ISSUE>-<n>.final.dead<k>` and named in `pipeline.log`. (3) A file that a ticket in flight names in its `Touches` is never granted to another ticket, even under a shared test or docs directory; shared paths that no ticket names stay shareable, and `grant_claim: changed` keeps its meaning.
Running projects: nothing is required.


## A full temporary directory blinded the coordinator; an Express ticket stuck with Tier 2 idle; a model only one machine could serve (2026-12-05)
Symptom, three cases from runs on a Linux server. (1) During full checks `/tmp`, a RAM tmpfs of about 32 GB, filled (ENOSPC). The coordinator session could not run one command, since its CLI writes each command's output under the temporary directory, so it stopped its wake-up job and asked the owner to free space; the main disk had hundreds of GB free, and the pipeline kept starting checks. (2) An Express ticket got `bin/review` exit 2 four times and went STUCK in review: no Tier 1 reviewer of a vendor the implementers had not used was eligible for about ten days, while the Tier 2 pool was idle. The coordinator moved it to the Standard lane by hand. (3) A roster copied from a laptop to the server listed models of a provider logged in only on the laptop; every draw of them failed with "Model unavailable: <id>" (exit 1), was taken for an ordinary error and was cooled 30 minutes, then drawn again.
Cause: (1) nothing measured free space, and the temporary directory is a separate filesystem from the repo's disk. (2) the Express review had no path out of an empty Tier 1 pool except waiting and a CRITICAL alert; the stricter Standard review was never tried by itself. (3) run-model knew "unavailable" only for a missing CLI, and nothing compared the roster with what the CLI lists on the machine it runs on. The model id itself was right.
What the runtime does now: (1) every pipeline pass runs `lib.space_low` on the repo, its worktrees directory, the temporary directory, `/tmp` and `CLAUDE_CODE_TMPDIR`; below min(`pipeline.min_free_gb` 10, `min_free_percent` 20 of the size) the pass holds: no ticket step advances, no merge, no auto start, running checks and model runs go on; a CRITICAL alert names the filesystem, `pipeline status` prints `HOLD:` under `RUN:`, `wait-approval` wakes once per hold, `pipeline start` refuses (`--force` overrides); the hold lifts by itself. (2) `bin/review` with `POOL=express_review` and fewer eligible Tier 1 reviewers than it needs hands the round at once to the Standard review (one Tier 2 reviewer, its usual backup, wait and alert, never an implementer's model), logged `review fallback: Express -> Standard` and in state.json `review_fallbacks` with `lane` standard; the next round tries the Express pool again. (3) a run whose output says the model is unavailable (`UNAVAILABLE` in run-model, plus an adapter's `unavailable_patterns`) has status `unavailable` and is cooled for a day; `run-model discover` reports roster ids the CLI does not list on this machine (`not_listed`) and `--apply` cools them for a day with the provider to log in.
Running projects: nothing is required; the pipeline and run-model pick it up at their next call. A project on another machine gets it when its copy of maxxfactory is updated (`bin/remote` copies this checkout at `move` and `start`); then `bin/run-model discover --apply` there cools the models that machine cannot serve.

## Orphaned test runs kept the build slots on a Linux server (2026-12-04)

Symptom: on a fresh Linux server, every silence stop of a full check left the node test runner alive, reparented to init; it held the machine-wide build slots, so each rerun waited at 0% CPU until the next stop. Separately, a ticket whose worktree could not be removed stayed approved but unpushed.
Cause: `worktree_processes` relied on `lsof`, which was not installed, so every reap was a no-op; the runner also ignored SIGTERM. `bin/finish` runs under `set -e`, so a failed worktree removal stopped it before the push.
Now: on Linux the worktree's processes are read from /proc; a reap escalates to SIGINT, then SIGKILL, for whatever still runs in the worktree; a worktree that cannot be removed is reported and left to `bin/gc`, and the push still runs.

## After a move, ticket files still named the other machine's paths (2026-12-07)
Symptom: a run moved to a server and back resumed with state.json right, yet its first rounds failed or reported the wrong tree. The ticket files' `CHECKS_FAST:` lines started a script under the server's home, the findings of the interrupted rounds pointed implementers at the server's worktree paths, and the worktrees' `.env` files written there by `setup` kept the server's paths. The coordinator rewrote each file by hand before the rounds could go on.
Cause: `_arrive` rewrote home paths in state.json only. The run also reads the ticket files (their check lines run as written), the briefs, findings and check scripts of the tickets in flight (`pipeline fix` and `retry` reuse them), the project's own scripts, and each worktree's `.env`.
What the runtime does now: `_arrive` also rewrites the other machine's home paths, with the rule state.json follows, in those files: `tickets/`, `bin/` and the top-level files of the project directory, every file of an in-flight ticket under `briefs/`, `out/` and `pipeline/`, and the `.env` of the repo and of each worktree. Logs and the files of done tickets are left as they were: they are evidence, not input. It prints how many files it changed. The move test checks a ticket file, an in-flight finding and a worktree `.env` are rewritten, and a done ticket's log is not.
Running projects: nothing is required. A project that moved before this and still has such paths: run `bin/remote _arrive <repo>` on the machine that holds it (it is repeatable).

## The project page in Linear stopped syncing once PLAN.md grew past Linear's limit (2026-12-12)

Symptom: `milestone add` created every issue, then failed with `Argument Validation Error` on `projectUpdate`; every
later plan sync would fail the same way. Cause: PLAN.md had grown to about 400 KB (a long Decision log and many
milestone sections), and the whole file was sent as the project content. Fix: `bin/linear` fits the content under
`CONTENT_MAX` (100,000 characters): the largest sections become a pointer to PLAN.md on the project branch, and the
Decision log is shortened last, keeping its newest entries. PLAN.md in the repository is never shortened.

## A release waited on the owner to move a signature to a commit with the same output (2026-12-13)

Symptom: a release candidate was ready, every check green, and the coordinator held it for about 45 minutes asking the
owner, twice, to move their signature from the signed commit to a new one: first a merge of the default branch, then the
same merge plus a fix to one check script. The reviewed site files were identical to what the owner had signed. The owner:
"It does not make any sense to make me sign a specific commit just because of a SEO check."
Cause: the project's release gate accepted only notes after the signed SHA, and the run rules listed "an open gate
waiting for sign-off" and "approvals" among the owner's decisions, so the coordinator treated a commit change as a new
sign-off and asked.
What the runtime does now: a signature approves the output reviewed, not a commit. The coordinator carries it forward by
a decision (`--source check:` with the diff of the reviewed paths and the checks) when only merges, rebases, CI, check, test,
tooling or script changes happened, and asks again only when the user-visible output changed beyond the drift tolerance.
A gate that pins the signed SHA is fixed to accept a recorded carry-forward. More generally the owner is asked only to
spend money, for an irreversible production action, for a product or design choice with no default, or for an access;
a technical decision with a recommendation is taken and logged. The earlier timeout for unanswered requests was superseded on 2026-12-21.
Running projects: on the next resume, open asks in `.maxxfactory/owner-decisions.md` that are no longer the owner's are decided and
removed. A project gate that pins the signed SHA is changed as above.

## Spotlight indexes hundreds of thousands of files in the caches of the coding CLIs and package managers (2026-12-14)
Symptom: the code folder is excluded and `bin/spotlight check` passes, yet `mds` and `mdworker` stay busy. `mdfind -onlyin <dir> -count` shows about 280000 items in `~/Library/Caches`, 90000 in `~/.npm`, 70000 in the state directory of one coding CLI and thousands in the others. Cause: the runtime only checked the folder that holds the repo; the caches live under the home directory, and a directory whose name starts with a dot is indexed like any other. Adding fifteen folders one by one in Search Privacy is slow, and a script cannot do it for the owner: `sudo` cannot ask for a password in an agent session ("a terminal is required to read the password"), and with an administrator prompt the list (`VolumeConfiguration.plist` under `.Spotlight-V100`) still cannot be read without Full Disk Access.
What the runtime does now: `bin/spotlight caches` checks those folders and is part of init step 13. `bin/spotlight exclude [DIR...]` prints one `sudo` command for the owner's own terminal; as root it appends the paths to the list, keeps a copy of the file, restarts `mds`, reads the list back and fails when an entry is gone or the file cannot be read. The caches never block a run, unlike the code folder. Folders with documents the owner searches for are added only by name. The write as root is covered by the self-test on a file of its own; on a real machine the read-back and `bin/spotlight caches` are the proof.
Running projects: nothing to do. To exclude the caches on a machine already set up: `bin/spotlight exclude`.

## Hundreds of entries in `git stash list` after a few weeks of runs (2026-12-14)
Symptom: the owner's `git stash list` holds several hundred entries named `rebase-wt-<worktree>-<pid>-<time>`, most of them for tickets merged long ago, each with the code and the untracked files of one round.
Cause: `bin/rebase-wt` stashed the uncommitted work, fast-forwarded and applied it. On a conflict, and whenever `stash apply` could not restore an untracked file, it kept the entry as a backup and exited 3. The merge round resolved the worktree and was told never to drop a stash; no script dropped it either. The stash stack belongs to the repo, not to a worktree, so every kept entry landed in the owner's own list. A failed fast-forward also left the work in the stash only.
What the runtime does now: `bin/rebase-wt` never stashes. The uncommitted and untracked work is a `maxxfactory-wip` commit of the ticket branch, rebased with the ticket's commits and turned back into uncommitted work; a conflict leaves the rebase in progress for the merge round, and an untracked file whose path now exists on the branch is one of its conflicts. `bin/gc` drops the entries older versions left, each only when no worktree of the repo has that name and no ticket of that name is in flight or queued, under the lock of `rebase-wt`; it logs the commit id of each (`was <sha>`), which `git stash apply <sha>` still takes until git prunes it. Entries with any other message are never touched.
Running projects: nothing to do, the next `gc` of `pipeline run` drops them (`bin/gc --dry-run` lists them first). A worktree an older `rebase-wt` left with unmerged files and a kept entry is resolved as before; its entry goes when the worktree does.

## The Spotlight server at 20 GB and fseventsd above 100 % CPU with the code folder excluded (2026-12-15)
Symptom: `bin/spotlight check` passes and the indexer (`mds_stores`) is nearly idle, yet the Spotlight server `mds` uses about 80 % CPU and 20 GB of memory, `mds_stores` holds 28 GB, and `fseventsd` stays above 100 % CPU for most of a day. The machine load stays above twice the core count and every check slows down.
Cause: an exclusion stops the indexing, not the events. Every write under an excluded folder still goes through `fseventsd` to `mds`, which drops it only after receiving it. A project's tests copied a whole site into an isolated build directory inside the ticket worktree for each test, and one worktree held 29 GB of such caches while its checks ran: millions of writes an hour. `killall mds` (launchd starts it again at once, the index is kept) brought `mds` to 62 MB and `fseventsd` to under 1 % CPU, for as long as the writes stayed low.
What the runtime does now: `bin/spotlight load` reports a Spotlight server process at or above 50 % CPU or 4 GB, and `bin/eta` prints it as a `SPOTLIGHT:` line. Every `spotlight_minutes` (10) the pipeline removes the build caches a project lists in state.json `pipeline.cache_paths` from each in-flight worktree in which no process runs, and restarts `mds` when it is overloaded, at most once per `spotlight_restart_minutes` (60). An agent never types a password: the restart is `sudo -n /usr/bin/killall mds`, which works only after the owner ran, once per machine in a terminal app, the one-command sudoers rule that `bin/spotlight allow-restart` prints. Init step 14 asks for it and checks it (`allow-restart` exits 0 once allowed). The rule cannot be installed with `!` in an agent's session: `sudo` there has no terminal to ask the password. Without that rule a CRITICAL alert names the command. The restart treats the symptom; listing the caches, or writing them outside the worktree and removing them after each test, removes the cause.
Restarting `mds` buys minutes: ten minutes after a restart it was back at 84 % CPU and 2.4 GB, and `fseventsd` had grown to 5 GB, because the writes went on. So the volume is now a rule: a worktree holding more than `pipeline.churn_gb` (10 GB) of generated files (dependencies left out, measured every `churn_minutes`, 30) gives a `REPLAN:` line that asks for a ticket making the checks write less, and planning measures what the checks write during the rehearsal and puts that ticket first when they write too much.
Running projects: on a project whose tests write build caches into the worktree, set `pipeline.cache_paths` (e.g. `bin/state set pipeline.cache_paths '[".tmp/build-cache*"]'`), and run `bin/spotlight allow-restart` once per machine. Nothing else; the pipeline picks up the new code at its next tick.


## A coordinator started on a server waits on Claude Code's folder-trust question, and `!` cannot attach to answer it (2026-12-15)

Symptom: after `remote move`, `remote start` printed `WAITING` because Claude Code asked whether the folder was trusted. The owner ran `! bin/remote attach --session <name>` from their coding session and got `open terminal failed: not a terminal`: a `!` command has no terminal, so tmux cannot attach. The run sat idle until the owner opened a separate terminal.
Cause: the 2026-12-04 rule left the answer to the owner. On a server nobody sits at the screen, and the folder is the run's own copy of the repo that the owner just moved there.
What the runtime does now: `remote start` answers Claude Code's startup confirmations in the tmux session it opened: the folder-trust question and the bypass-permissions warning (`STARTUP_PROMPTS`). It selects the yes option and confirms, prints `answered <question> there: yes`, and stops looking once the screen is quiet. Only a question with no yes option on screen, or one still there after three answers, prints `WAITING`, with the attach command to run from a real terminal. No other question is answered.
Running projects: nothing to do. The next `remote start` uses it.

## A coordinator on a server had to be started by hand to run under another login (2026-12-15)

Symptom: the owner wanted the coordinator on a server to run under a second Claude Code login, whose weekly quota had more room. `remote start` always started Claude Code with the default login, so the session was started by hand in tmux with `CLAUDE_CONFIG_DIR` set, outside the command that answers the startup questions.

Cause: `remote start` built the coordinator's command from the adapter's full-access flags only; it had no way to name a login.

What the runtime does now: `remote start <repo> --account <login dir>` (`~/.claude-b`, `~` or an absolute path) sets the adapter's `account_env` (`CLAUDE_CONFIG_DIR`) for the coordinator, after checking that the directory exists there; a relative path is refused. A session that already runs is left as it is, and the command says that `--account` was not applied (`remote stop` first). Without `--account`, nothing changes.

Running projects: nothing to do. A coordinator started by hand keeps running; the next `remote start` can name the login.

## Runs take hours per ticket; a release slips a day on test time

**The full suite ran per ticket and the suites grew without a budget (2026-12-17).** On a content site with about 3,000 tests the full gate took close to 3 hours; single check commands took 35 to 48 minutes; the test runner was capped at 4 workers on a 32-core server. On another project every ticket paid a full ~3 h check after its review approved, and a release moved by a day. Causes: the two-level checks still ran the full suite once per approved ticket (stage `final`), a project without `checks_fast` ran it every round, nothing measured how long checks took, and planners, pre-mortems and reviewers kept adding tests and guardrails with no cost attached.

What the runtime does now:
- A ticket runs its own checks only (`checks_fast`: the tests of what it touched plus a smoke set, about 10 minutes; `bin/gate ticket` picks them). The pipeline approves on them; stage `final` runs the full suite only with the opt-in `pipeline.final_per_ticket`.
- The full suite runs once per release: `bin/gate release` shards it longest-first over every core, holds new shards while the load is above the cap, runs one shared setup and gives every shard one shared cache directory (`MF_GATE_CACHE`) and its share of cores (`MF_JOBS`).
- Durations are recorded (`pipeline/timings.jsonl`, `CHECK_TIME` marks, `gate/runs.jsonl`, `gate/durations.json`). Over budget (10 min a ticket check, 20 min a release gate): a `SLOW:` line in `pipeline status` or a `WARN gate:` line naming the slowest files to split or condense.
- Prompts: implementers add the fewest tests that pin the change, parametrized; reviewers report test bloat as `major`; plan reviews and pre-mortems treat a guardrail that only adds tests or checks as `hardening` unless it names the production harm it prevents. Plans carry an execution-time budget and take the fastest safe lane by default. Production protections (publish safety, secrets, no force push, no skipped hooks) are unchanged.

## Current model IDs can hide outdated coding tools (2026-12-19)

Model discovery kept the roster current while CLI update settings could drift. The runtime now checks user settings on entry and during runs, prefers native automatic installation, and schedules recognized package installations separately. It reports settings it cannot safely repair.

## pbcopyenv fails on a Linux server: `command not found: pbpaste` (2026-12-19)

Symptom: on a Linux server, `! pbcopyenv NAME` printed `pbcopyenv:7: command not found: pbpaste` and wrote nothing; the owner could not hand over a key.
Cause: the helper read the clipboard with `pbpaste` only (macOS). A server has no clipboard, and a `!` command of an agent session has no terminal to ask in.
Now: `shell/pbcopyenv.zsh` reads `pbpaste`, `wl-paste`, `xclip` or `xsel`; with none, it asks in the terminal without echo; with no terminal either, it writes nothing and prints the line to run in a terminal of that machine. The self-test covers the three cases. A shell that pasted an older copy of the function into `~/.zshrc` keeps the old behaviour until it sources the file instead.

## Runtime copies drift across machines (2026-12-19)

Independent runtime edits left useful fixes on separate machines and branches. Reconciliation preserves both commit histories and pending changes before combining them. Worker runs set `MAXXFACTORY_MODEL_RUN`. The ETA hook also recognizes workers from a coordinator launched before the upgrade. Ticket-owned note paths and Linux secret entry remain supported. Clipboard tests isolate command lookup from the host desktop. Portable fixtures normalize temporary paths before comparing worktree locations.

## Attaching to a running project left no way to give instructions (2026-12-19)

Symptom: a terminal showed a blank pane or a status view. A similar session name could hide the fact that the coordinator had exited.

Cause: an alternate CLI was launched with worker flags and closed input. The normal launcher supported only one coordinator CLI. A named attachment could create an empty shell.

The runtime now launches either supported coordinator CLI in the foreground through `bin/remote coordinate`. It requires terminal input and output, rejects worker flags and keeps model and login selection separate. Remote starts open a dedicated coordinator window. Named attachments use an exact session and never create a replacement. The pipeline and worker jobs continue in the background.

Existing interactive sessions need no change. To replace a legacy service, hand off the run, retire the old coordinator and its restart loop, then run `bin/remote coordinate` from a project terminal. Preserve active worker jobs.

## A VPS update did not say how to reconnect (2026-12-19)

A session name alone left the owner to reconstruct the login and target. The launcher and location check now print a pasteable SSH command. The run stores the SSH destination in its tmux session so the coordinator can reproduce the command with `bin/remote link` in every VPS reply. The command targets a live interactive window and stays out of shared project records.

## Verified runtime updates stayed local (2026-12-19)

The update workflow required a second request to commit. A working fix could therefore be missing from the shared branch. A request to change MaxxFactory now authorizes delivery of that update unless the requester limits it. After verification, `bin/update-push` commits only the named files, pushes to the configured upstream and checks the remote commit ID. Earlier local commits or remote divergence stop delivery before the commit. Each managed project retains its own publishing rules.

### The ticket queue ended with unpublished commits (2026-12-19)

A release shipped before follow-up work finished. The clock then stopped with every ticket done and a green suite on the project branch. The next coordinator assumed the follow-ups had shipped. Check `bin/gate delivery` against the intended branch before project closure. Record the exact commits and decisions for work left behind.

## Planning sessions become expensive run coordinators (2026-12-19)

The roster preferred Tier 0 plan reviews and Tier 1 coordination, but account detection could not identify the active model. A session that planned with a frontier model could keep it for hours of implementation coordination, and launchers could inherit an expensive CLI default. Drafting now has its own Tier 0 role; the planner identity survives coordinator handoff. Phase checks and a transcript-aware hook stop unapproved transitions, launchers select Tier 1 explicitly, and lower-tier planning needs explicit scoped approval before a worker starts. Generic technical approvals and requests to implement cannot approve a tier-cost exception. Legacy settings remain readable and old unattended jobs without session metadata continue until interactive resume.

## Cleanup missed most of the code folder (2026-12-20)

A collector limited to configured ticket directories missed manually created worktrees, broken registrations, nested orphan directories, empty roots and loose logs. Detached project anchors could still have queued work; directory timestamps could be old while source files were recently edited. A stale configured branch prevented Git inspection, and resolving HEAD inside each candidate could mistake unique commits for merged work.

`bin/gc` and `bin/clean` now share one engine across registered checkouts and canonical and legacy roots. Every related project's queue, anchor and running processes are protected. Recent file edits, locks, interrupted Git operations and missing registrations with staged indexes block removal. Comparisons use verified commit IDs resolved in the caller. Automatic collection handles completed and merged idle checkouts plus generated leftovers. Explicit cleanup can archive dormant orphan work, retire anchors only after delivery verification, and clean named untracked scratch directories within a specified folder.

Recovery preserves HEAD in a Git ref, staged and unstaged binary patches, and ignored and untracked private files without changing the original index. Only untracked generated dependencies are omitted. Recovery diffs bypass display converters, colors and external diff tools; changed clean/smudge-filtered files stay for dedicated recovery. File signatures, ownership, locks and process activity are rechecked after backup. Recovery stays outside a requested folder-wide cleanup scope when an external archive directory is supplied. No state migration is needed. New collector invocations use the engine; an already running clock keeps its loaded Python code until its normal restart. Run `bin/gc` directly for immediate collection, and restart the clock during the normal coordinator handoff without interrupting worker jobs. `bin/clean --repo <repo>` previews remaining items.

Ignored scratch can still contain a pinned test input. The scratch collector preserves paths referenced by tracked source and documentation; folder-wide sweeps inspect other repositories for cross-project inputs and pass them with `--keep`. Age and ignore status alone do not prove that a file is unused.

## Conflicts survived without a merge marker (2026-12-20)

A failed stash application can leave unmerged index stages without MERGE_HEAD or a rebase directory. A combined conflict diff is not a replayable ordinary patch. Cleanup now checks `git ls-files --unmerged` directly and preserves unresolved checkouts, including during explicit orphan eviction. It also preserves skip-worktree and assume-unchanged indexes, records index stages in recovery metadata, and rechecks them before removal so concurrent staging changes are detected even when status filenames stay the same.

## The owner had to ask whether the session could close (2026-12-20)

A final report listed delivered work and remaining findings. It left the owner guessing whether closing the chat would interrupt anything. The queue and delivery checks each answered only part of that question.

The coordinator now states the outcome of the requested work and whether the session can close. For project runs, `bin/gate session` checks delivery, handoff gaps, decisions and active work. A positive answer also requires explicit confirmation of checks and commitments outside the runtime. A paused run or handoff includes what remains and how to resume.

## Repeated questions and early exits during delivery (2026-12-21)

A coordinator repeatedly asked whether to reduce scope after a delay or a long review, even after the owner had answered. It also requested persistent settings in sessions that already had the required access. Some runs stopped with checks or delivery still pending.

The ETA generated questions from timing data, the Stop hook repeated them, and the ticket clock ended before session verification. Closed decision history could also look like a pending request.

Planning now batches essential choices, login needs and delivery permissions. The coordinator uses approved defaults, challenges close calls independently and replans delays without changing scope. Routine ticks stay internal. Session permission checks avoid redundant settings changes. A finished queue leads to delivery checks and recovery until the session gate passes. Only an explicit pause, handoff or genuine external blocker justifies stopping early.

Existing runs can resume with `/maxxfactory-continue`. Reconcile stale owner waits with the decision log and retain unresolved approvals.

## A fresh move shipped recovery archives and started with a partial checkout (2026-12-21)

A new run took a long time to transfer. After an interruption, a branch and Git worktree record looked ready while files and run state were missing.

The move ran repository-wide cleanup, then copied the recovery files that cleanup had just created. It released ownership before copying and ignored Git repair and setup failures.

Moves now leave cleanup to the collector. They skip clean, merged ticket checkouts marked done and exclude current and legacy recovery storage in both directions. A pending marker outside the copy blocks startup. The move compares Git identity, index, working changes, state and live inputs, checks repair and setup, then transfers ownership. Retrying the same move verifies file checksums and finishes the handoff.

## Actionable requests were buried in status or mixed with agent work (2026-12-21)

A coordinator listed routine repairs, timing assumptions and runtime maintenance alongside a possible missing permission. Direct waits were scattered across ticket state, alerts and informal notes. Some reports omitted them entirely. A repeated runtime sync could also overwrite an edit on the execution host.

The coordinator now investigates and handles safe technical choices itself. Independent review can challenge its choice. A new critical request needs evidence of the checks made and the reason a human must act. The shared action list groups direct dependencies, includes login actions and separates optional choices with defaults. It ignores inherited waits and tracker synchronization tasks. Unstructured old notes still require reconciliation before closure. A project update shows the current numbered list even when the ticket clock has finished.

Setup, move and start protect local edits in a server runtime checkout and fast-forward published changes. Project-specific edits stay on that machine unless independently authorized for the shared runtime.

## Coding agents appeared as co-authors on commits (2026-12-21)

Commit messages could acquire model credits from a supplied body, a configured trailer, a reused ticket commit or a coding tool. A prompt alone could not cover these paths.

Ticket integration and runtime delivery now strip recognized agent co-author lines and check the resulting message before publication. An optional pair of Git hooks filters ordinary commits during preparation and after editing. Human co-authors, sign-offs and existing history stay intact.

## The runtime still used retired names after a rename (2026-12-21)

Skills, settings, scripts and tests used different names for the same runtime. An older configuration path also held live rosters and credentials.

MaxxFactory now uses one module, one default configuration directory and the `MAXXFACTORY_` environment prefix. Existing coordinators retain their session identity when the previous configuration path links to the current directory. Idle projects can migrate private state without losing recorded paths. Only an explicit previous namespace extends branch cleanup.

## A model fit for planning and coordination had to switch or ask for an exception (2026-12-22)

One session planned on a strong flagship model, then wanted to coordinate the same work. Each roster entry held a single tier, so the phase gate refused one of the two phases whichever tier the entry was given.

An entry now has a primary `level` and may hold more tiers in `also`, from the tier table or the roster. Phase checks and role draws accept any tier the model holds; an entry's own value wins over the table. Plan reviews still go to another vendor than the author's.

## A run with plenty of quota is still slow: every ticket waits for its own review (2026-12-23)

An owner had more quota than time for a few days. The process could not use it: ticket work was limited to one tier, one strong model could not take everything, and each ticket held a check slot for the whole length of its review, then came back for fix rounds one by one.

The owner can now turn on a Blitz until a date (`bin/blitz on`). The agents they name take every ticket, a ticket merges to the project branch on its checks, and the reviewers they name read the combined diff of each group. Findings become fix tickets (one at first; one per area since the lesson "One review, one huge fix ticket").

Decisions recorded with it:

- "Nothing unreviewed reaches the project branch" and "approved before done" hold outside a Blitz. In a Blitz the line moves to the release gate and the delivery, which refuse while a review is owed. Tickets with a risk flag follow the same path and are read first.
- The coordinator still never implements. Parallel sessions of its own model are faster than one session doing the work, and the coordinating session keeps its context.
- The owner may name the authors' model as a reviewer, next to at least one other model. When only the authors' model had quota, the group passes and every status names it.
- The mode ends by itself. A setting that lifts reviews and has no end date would become the normal process.

Two traps found while building it. With a few named agents, a quota outage used up the retries of every ticket within the hour, so an outage now waits for the reset and costs no try. A reviewer that answers without a verdict also cools down, and that is a failure, not an outage: counting it as one would retry for ever.

Running projects change nothing until their owner asks for it.

## Every small ticket pays for a worktree, an agent and a check run of its own (2026-12-23)

Symptom: a run with many small tickets fills every place and the machine, and finishes few tickets per hour. Each ticket creates a worktree, starts an agent that reads the same code again, runs the same checks and gets its own review. Tickets that touch the same files wait for each other through all of it.

Cause: the worktree was the unit of work whatever the size of the ticket. Planning could merge small tickets into one, but only before the run started, and the commits per ticket were lost.

What the runtime does now: `auto_start` puts small tickets of one area in one worktree with one agent (`bin/pipeline`, "Batches"). The agent records each finished ticket, and the merge makes one commit per ticket.

Decisions recorded with it:

- Batches replace waiting, not parallel work. With a free place for every ready ticket, tickets still run side by side.
- A whole milestone is not one batch: tickets would run one after the other, and one blocked ticket would hold all of them. The limits are five tickets and 600 changed lines.
- Large tickets and tickets with a risk flag keep their own worktree. Only the owner widens that. On a project whose tickets are mostly of 300 to 400 lines, or mostly flagged, few batches form: check the sizes and the flags before expecting a gain.
- "Implementers never commit" has one exception, a command that commits only in the worktree of a batch and only for one of its tickets.

Traps found while building it: a ticket that had just left a batch was grouped again in the same pass, because the settings were read at the start of the pass; and the time per ticket must be divided by the size of the batch, or the ETA counts the same hours several times.

## One review, one huge fix ticket: the fixes of a Blitz hold half of the places for hours (2026-12-23)

Symptom: in a Blitz almost every group review returns findings, 30 to 70 of them with two reviewers. The one fix ticket that takes them all runs for hours, several of these fill half of the places, and other tickets wait for the many files they hold.

Cause: the unit of the fix was the review, not the code. Findings about unrelated files waited for each other in one session. The ticket was also started at once, without a look at the files other tickets were changing.

What the runtime does now: `bin/pipeline` (`split_findings`) makes one fix ticket for up to 8 findings, else one per area, at most 6. Findings of one file stay together, so two tickets never share a file. Files go together when their findings name each other. Each ticket names the files of the others and leaves them alone. They are first in the queue and start like any ticket, when a place and their files are free, also when `auto_start` is off.

Decisions recorded with it:

- The group is settled when all its fix tickets are merged. `bin/blitz settle` closes only the ones that do not move; the group goes on waiting for the others.
- The fix tickets of one review count as one ticket towards the next group. Counted one by one they would almost fill a group, and each review would cause the next.
- States written before the change hold one fix ticket per group and are read as before. A big fix ticket that is already running goes on as it is.

## The disk fills with caches, Docker leftovers and test files no repository owns (2026-12-23)

Symptom: a development machine with several projects had about 1 % of its disk free although `bin/gc` ran every hour. A Linux server had filled its disk with one Node compile cache. The pipeline held for free space and waited for a person.

Cause:

- `bin/gc` and `bin/clean` look at one repository. Package caches, the Docker build cache, untagged images and temporary files belong to the machine, so no script removed them. Test runs add to them all day.
- A removed test container leaves its unnamed volume behind, and nothing refers to it afterwards. Hundreds had piled up.
- A finished project has no pipeline, so its last worktrees were never collected.
- The hold for free space raised an alert and freed nothing.

What the runtime does now: `bin/pipeline` starts `bin/sweep` in the background every `pipeline.sweep_hours` (24), and at once, at most hourly, during a hold for free space. One lock and one clock in the config directory serve every project of the machine.

Decisions recorded with it:

- Removing a container together with its unnamed volumes (`docker rm -v`) was tried and dropped: the dry run listed the stopped database of an idle project. Its data would have gone with it.
- The sweep never removes a running container (`docker-reap --stopped`), and a stopped one only a week after it stopped. The first dry run listed a shared test database: nine hours old, no compose project, no restart policy, no owning process, and in use by every check of a live project.
- A cache goes only above a size limit (10 GB). Emptying it every day would make each worktree download its dependencies again.
- What may hold another project's data needs the project's word: tagged images (`docker_image_only`) and unnamed volumes (`pipeline.sweep_volumes`). A Docker daemon on another machine is never cleaned.
- Not in the list, although they were large: the Go module cache and the Yarn 2+ cache (installed projects read them directly), simulators, models, recovery archives. A recovery archive is saved work, so a person decides.
- On macOS deleted files stay on the disk while a local Time Machine snapshot holds them: `tmutil listlocalsnapshots /` shows them. `du` counts files that APFS shares between copies more than once.

Running projects: a pipeline that already runs keeps its loaded code until its next restart. `bin/sweep` shows the plan now, `bin/sweep --apply` carries it out.
