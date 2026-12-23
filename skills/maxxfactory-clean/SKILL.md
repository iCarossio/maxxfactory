---
name: maxxfactory-clean
description: Leave a repository clean. Commits every meaningful uncommitted change to the current branch, deletes junk, removes orphan and finished worktrees and their branches, deletes local branches whose work is already merged or safely on a remote, and never destroys work in progress — it reports each one at the end with the command to continue it (/maxxfactory-continue). Uses the shared bin/clean and bin/gc engine, bin/pipeline status and bin/rebase-wt when the repo has a MaxxFactory run. Use when the user says "/maxxfactory-clean", "clean the repo", "commit everything and remove the worktrees", "remove orphan worktrees", "tidy up the branches".
---

# MaxxFactory: clean

**Caveman, always.** Your first action: invoke the `caveman` skill and keep it for the whole session. If it is not installed, follow its rules anyway.

`bin/<x>` is the `bin` directory next to this SKILL.md (`~/.claude/skills/maxxfactory-clean/bin/<x>` after `install.sh`); resolve it once and use absolute paths.

Goal: at the end, `git status` is empty, `git worktree list` holds only the main checkout plus the worktrees that hold work in progress, and every local branch is either the current one, a branch with work in progress, or gone. Nothing of value is lost: when in doubt, keep and report, never delete.

## Steps

1. **Where.** `git rev-parse --show-toplevel`, current branch, default branch (`git symbolic-ref refs/remotes/origin/HEAD`, else `main`). Nearest `.maxxfactory/state.json` (or `$MAXXFACTORY_REPO`): if found, this is a MaxxFactory project; read `branch`, `inflight`, `queue`, `done`; its worktrees directory is `<repo>-wt`, next to the repo (`bin/pipeline wt` prints it; an older state.json may also name a `worktrees_dir` elsewhere, which `bin/gc` still collects). A rebase, merge or cherry-pick in progress in the main checkout: stop and report it, touch nothing.

2. **What is in flight (MaxxFactory projects only).** `bin/pipeline status` and `bin/bgrun ls`. Every ticket in `inflight` or `queue`, its worktree and its `maxxfactory/<ISSUE>` branch are work in progress: never commit in, rebase, or remove them. If `pipeline run` is alive, do not race it: skip step 4 for its worktrees and say so.

3. **Uncommitted changes in the main checkout.** `git status --porcelain` and `git diff` (also `git diff --cached`). Read every changed and untracked file, then for each one decide:
   - **meaningful** (source, docs, tests, config the project uses): commit it to the current branch. Group by intent into small commits with conventional messages (`fix(scope): ...`, `feat(scope): ...`), never one catch-all "wip" commit. Run the project's fast checks first when they exist (syntax check, linter, the test file that covers the change); a change that breaks them is work in progress: leave it uncommitted and report it.
   - **junk** (logs, `*.log`, scratch output, editor and OS files, build output, `__pycache__`, temporary patches already applied): delete it. A kind of junk that will come back (a generated file, a log the tools write): add a pattern to `.gitignore` and commit that instead.
   - **unclear** (half-written code, a file you cannot tell apart from work): leave it, report it as work in progress.
   Follow the commit attribution rule in `/maxxfactory-run`. Never list a coding agent as a co-author. Verify each new commit with `bin/commit_message.py check`.
   Never commit secrets (`.env`, keys, tokens, `credentials*`): leave them, warn. On the default branch, commit only when the project already commits there (look at `git log`); otherwise create a branch first.

4. **Worktrees and unused files.** Use the shared collector for every repository, including one without project state:
   - `bin/clean --repo <repo>` previews all registered checkouts, canonical and legacy worktree roots, unregistered directories, empty containers and old loose logs. `--within <folder>` limits filesystem removal to that folder. Review the plan, then repeat with `--apply`.
   - Automatic `bin/gc` uses the same engine. It removes done ticket checkouts, clean merged checkouts idle for at least 24 hours, generated-only orphan directories, empty roots and old loose scratch logs. It preserves unresolved orphan work and reports `GC orphan` with exit 1. The pipeline runs it every `pipeline.gc_minutes` (60 by default). A clock already running during a runtime update keeps its loaded code until its normal restart; call `bin/gc` directly for the new engine now, and preserve worker jobs during the next clock restart.
   - Every related project's queue, in-flight paths and branch are protected, including detached project anchors. Primary and current checkouts, locks, paused Git operations, unresolved index entries even without merge markers, hidden index flags, recent source edits, processes with open files or a working directory inside the target, symlink roots and independent repositories stay. Unavailable process inspection or unreadable project state blocks removal. Changed files using Git clean/smudge filters require dedicated recovery and stay. Recovery patches ignore display converters, colors and external diff tools. Never kill another session to clean a folder.
   - For a request to remove dormant orphan work, use `bin/clean --repo <repo> --archive-orphans`, review, then add `--apply`. This explicitly evicts unclaimed work idle for at least 24 hours after saving commits in recovery refs, staged and unstaged binary patches, and untracked and ignored private files. It does not modify the original index. Generated dependencies and caches are omitted only when untracked. Automatic collection never enables this option.
   - For a closed project anchor, also pass `--retire-projects`. The collector requires no open tickets and a passing live `bin/gate delivery`; unverified project branches and state stay. Retiring a delivered anchor preserves its runtime evidence in recovery storage.
   - Main-checkout scratch files are opt-in: add `--scratch .tmp` (repeatable for other known scratch directories). The named directory must be inside the checkout and contain no tracked files. Old untracked files are archived; recent files, active jobs and nested repositories stay. Paths referenced by tracked source or documentation in this repository stay too. Before a folder-wide sweep, check other repositories’ instructions, tests and config for inputs in these scratch folders, then pass each as `--keep <path>`; a pinned export remains a source input even when ignored and old. `--keep` also protects entire folders and worktrees. Never classify source, datasets or runtime state as scratch.
   - Recovery defaults to `.maxxfactory/gc/`. Use `--archive-dir <private-folder>` outside a cleanup scope when cleaning an entire code folder. Each recovery directory contains `recovery.json` with the original path, recovery ref, restoration instructions and omitted generated paths, plus patches and `files.tgz`. Keep archives until their contents are no longer needed; never delete them during the same cleanup.
   - Missing worktree registrations are removed individually only after verifying their saved index has no staged work and preserving HEAD. Never use blanket `git worktree prune`: it can discard the only surviving staged index.
   - What belongs to the machine and not to a repository (package and build caches, Docker leftovers, stale temporary files) is the work of `bin/sweep`: it prints a plan, `--apply` removes it. The pipeline does this once a day. Use it here when the request names caches, Docker or disk space.
   - At project completion and before handoff, run `bin/gc` once more, then inspect `bin/clean --repo <repo>` for dormant directories and files. Report every protected item; a clean report must not conceal live or unmerged work.

5. **Branches.** `git branch -vv --format='%(refname:short) %(upstream:short) %(upstream:track)'`. For each local branch other than the current one, the default branch, the project branch and the in-flight ones:
   - fully merged into the current or the default branch (`git branch --merged`, or `git cherry` shows no `+`): `git branch -d` (`-D` only after `git cherry` proved every commit is in).
   - identical to its upstream (`[gone]` excluded, no `ahead`): the remote keeps it; delete the local copy and print the remote ref so the owner can restore it (`git branch <name> <remote>/<name>`).
   - upstream `[gone]` and every commit merged: delete. Unmerged commits, ahead of its upstream, or no upstream with commits of its own: work in progress, keep and report.
   Never delete a remote branch, never force-push, never rewrite pushed history.

6. **Stashes.** `git stash list`. The shared collector (step 4) has already dropped the entries an older `rebase-wt` left for worktrees that are gone (`CLEAN stash ...` or `GC stash ...`), while protecting live tickets across related projects. Report each one that is left (age, message, `git stash show --stat`); never drop a stash unless its changes are already in the current branch (`git diff stash@{n}^ stash@{n}` applies as a no-op), then drop it.

7. **Push.** Only if the current branch tracks a remote and the owner asked for pushes before (`state.json` `push`, or the request). Otherwise say how many commits are ahead.

8. **Report, in a few lines:**
   - Give the session closure statement from `/maxxfactory-run` under “End of session” for the cleanup itself. Preserve the final lines below.
   - committed: one line per commit (`hash subject`);
   - deleted: junk files, worktrees, branches (with the remote ref that still holds it), stashes;
   - saved: every patch or tarball written before a removal;
   - **work in progress**, one line per item: path or branch, why it was kept (dirty files, N unmerged commits, in flight, locked, unclear change), and what to do next. For a MaxxFactory ticket or orphan worktree: `/maxxfactory-continue` resumes it. For a plain branch or worktree: `git switch <branch>` (or `cd <wt>`) and finish it, or merge it with `git merge <branch>`.
   End with `git status --short` (empty) and `git worktree list`. If anything is in progress, the last line is: `Work in progress left: run /maxxfactory-continue to resume it.`

## Rules

- No work is lost: every removal of a worktree or branch with content of its own is preceded by proof it is merged, or by a saved patch or tarball.
- Never touch in-flight or queued tickets, locked worktrees, other repositories, remote branches, or pushed history.
- Never `git reset --hard`, `git clean -fdx`, `git checkout -- .` on the main checkout: delete junk file by file.
- Commit messages describe the change, not the cleanup.
