# maxxfactory

**A lights-out software factory for AI coding agents.** Tokenmaxxing, but every token goes to the right tier.

You bring a plan and the AI coding subscriptions you already pay for. maxxfactory turns the plan into a Linear project, then runs it unattended for hours, ticket by ticket, like a production line:

- **Design office.** The strongest model you have (Tier 0, frontier) plans the work. The process is sized to it first: a small change skips the reviews and goes straight to a flagship; a big plan gets a pre-mortem by a frontier model of another vendor: "we are at the deadline and we failed, why?"
- **Assembly line.** Cheaper models build each ticket in its own git worktree, many tickets in parallel; a ticket starts on its blocker's work without waiting for that blocker's review. Small changes, and projects on the `max` tier profile, are built by flagship models instead.
- **Quality control.** A model that did not build the ticket inspects it, preferably from another vendor. A ticket goes back to the line until it converges: checks green, review approved, one clean commit.
- **Lights out.** State lives on disk and in Linear, not in a chat. Runs survive restarts, quota outages and compacted sessions; you are called for a critical alert and for the decisions that are yours. Every update carries the progress bar and the ETA of every unfinished milestone, and the ETA is built on what the project measured, not on a promise.
- **Every machine at full capacity, nothing wasted.** Each role draws from its tier by the credit left on every subscription, so every plan is used before its reset. Models come back the minute their quota resets, credits are never bought (credits you already hold and declare are used last), and small atomic tickets plus capped review rounds keep tokens from being burnt in loops.

## Skills

Skills for Claude Code (or any harness that reads `~/.claude/skills`):

| Skill | When | What it does |
|---|---|---|
| `/maxxfactory-init` | once per machine | finds your CLIs and their accounts, asks which subscriptions you pay for, gives every model its tier, smoke-tests them, prints what each role can use and what is missing |
| `/maxxfactory-plan` | once per project | batches critical decisions, access and delivery permissions with your plan and KPIs, the tier profile of the project (`standard` or `max`), a rehearsal, a pre-mortem by a frontier model of another vendor, guardrails, the Express parts of the plan, then the Linear project with milestones, tickets and dependencies |
| `/maxxfactory-plan-more` | when the project grows | plans more work for an existing project, from new scope or from parked ideas. Sizes it first and gives it a lane: Direct or Express for a small change with no risk flag (no pre-mortem, no plan review), Standard (plan review only), Full (pre-mortem and plan review). Tickets or a QA pass join a current milestone, or a new milestone is added with its KPIs. Nothing is created before your approval |
| `/maxxfactory-run` | per project, for hours | continues through verified delivery and safe session closure. Runs the tickets: plan, review the plan (unless its text was already reviewed), implement, review the code, repeat until approved, one commit per ticket, Linear kept up to date; every update shows the bars and the ETA, what would accelerate the run and what it needs you to decide |
| `/maxxfactory-continue` | after a session ends | resumes from recorded decisions and keeps working through closure |
| `/maxxfactory-handoff` | when the coordinator changes | puts the run in a state the next coordinator session can take without a question, and prints the prompt to paste into it. The pipeline keeps running |
| `/maxxfactory-idea` | any time | parks your quick ideas, verbatim, in an "Ideas (unscheduled)" milestone, out of every ETA, until you promote them |
| `/maxxfactory-status` | any time | every configured model, its subscription, the share of its 5-hour, weekly and monthly quota used, and when each resets |
| `/maxxfactory-usage` | any time | tokens consumed, in total and per harness, today, over the last 7 days and the last 30 days |
| `/maxxfactory-clean` | any time | commits what is worth keeping, deletes junk, removes orphan and finished worktrees and merged branches, reports the work in progress to resume with `/maxxfactory-continue` |
| `/maxxfactory-update` | when the runtime itself must change | checks for rule conflicts, implements and tests the requested runtime changes, screens for private details, then automatically commits and pushes the update to the configured upstream unless you specify otherwise |

## Methodology

maxxfactory exists because cheap models write good code when the work is planned well, cut small and checked by someone else, and because most subscriptions expire unused. Each rule below answers a way long agent runs fail.

- **Sized before anything else.** The process weighs what the work weighs. `bin/milestone add --dry-run` gives every piece of work a lane, with the ETA of each: Express (at most 600 non-mechanical lines, no risk flag: one ticket, one worktree, a Tier 1 implementer, two Tier 1 reviewers of two vendors on the final diff, no pre-mortem and no plan review), Standard (at most 5 tickets: plan review only) or Full (the rest). A risk flag (auth, secrets, data migration, payments, an irreversible outward action) forces Full whatever the size. At the owner's request a change that qualifies for Express can go Direct: one Tier 1 model implements, one other Tier 1 reviews once, the first applies the findings, and the full checks decide. Mechanical lines (data files, deletions, one-line repoints) do not count. Inside a bigger plan, the groups of small tickets with no risk flag are found the same way (`bin/milestone parts`) and run as one Express ticket each, while the plan keeps its reviews.
- **Tokens in parallel, never in series.** Wall-clock time is the scarce resource; subscriptions are not. Reviews run side by side, and a ticket starts on its blocker's work as soon as that blocker's checks pass, without waiting for its review and merge; nothing unreviewed reaches the project branch, except in a Blitz.
- **Blitz.** For a few days, on the owner's words and until a date (`bin/blitz on`), wall time comes first: the agents the owner names (by default the coordinator's own model, on all its accounts) take every ticket whatever their tier, a ticket merges to the project branch on its checks alone, and the adversarial review reads the combined diff of a group: every 8 merged tickets, at each milestone end and when nothing else can move. Findings become small fix tickets, one per area of the code, which run side by side while the work goes on. The release gate and the delivery refuse until every group is reviewed. At the end date the normal process is back by itself.
- **Facts before opinions.** Before any model reviews a plan, the planner rehearses the change in its bluntest form and runs the full checks. Reviewers get the result and look for what a run cannot find.
- **Planning with the brain.** Thinking is done by the strongest models; typing by cheaper ones. A Tier 0 frontier model plans the project; a Tier 1 flagship (the coordinator) runs it and writes every ticket's brief; Tier 2 models implement and review it. The planner and the coordinator never write code, and the hands never decide scope. Where a failed round costs more than quota, the typing moves up a tier: Direct and Express changes, and every ticket of a project on the `max` profile, are written and reviewed by Tier 1 models.
- **KPIs.** No plan starts without measurable expectations: each KPI has a target and a way to measure it (a command, a query, a count, a date). "Works well" is refused.
- **Definition of done.** Every ticket carries its acceptance criteria and its checks (`CHECKS:` line). Done means the checks pass, a reviewer approved with no blocking finding, and the work is one commit on the project branch. The one exception is the Direct lane (a small ticket with no risk flag, or a whole change the owner asks to run so): after its single review, the fix is judged by the full checks alone. In a Blitz the reviewer reads the ticket with its group, after the merge and before anything ships.
- **Project closure.** When tickets finish, `bin/gate delivery` checks both project branch tips against the live destination on origin. Record a decision for each deferred commit. Keep the project open until the check passes. The command never publishes.
- **Can I close this session?** The final reply answers explicitly. For a project run, `bin/gate session` checks for remaining work. After confirming the required checks, reporting, publication and any work outside the runtime, the coordinator runs `bin/gate session --confirmed`. On success the reply says **Work complete. You can safely close this session.** Until then **Work in progress.** is an intermediate update. The coordinator fixes, monitors and rechecks until successful, unless explicitly paused, handed off or out of authorized ways to progress. A completed plan or handoff describes only that task. See the run skill’s “End of session” section.
- **What needs you?** Run `bin/decision actions` from the execution checkout at any time. Project updates lead with the counts and numbered list of optional decisions and blockers. A shared requirement counts once even if several tickets depend on it. Optional choices have defaults and never delay work. The coordinator handles scheduling, technical choices, test repairs and routine recovery, using an independent reviewer when needed. It checks existing authorization before escalating a missing grant.
- **A date that owns up.** The ETA rests on what this project measured (a ticket from start to merge, every round), never on an estimate alone, and every reading is checked against the schedule's own past: a date that keeps moving is stretched by its rate of movement, and past 0.8 hours per hour it is forecast from what the run really finished in those hours. The bars always show one date in one format, and each open milestone says how many of its remaining tickets run on the direct, express and full lanes. No message goes to the owner without it while a run is active (`bin/eta-guard`).
- **Tier profiles.** A project runs on the `standard` tiers or, at the owner's choice when it starts, on `max`: Tier 0 plans and Tier 1 implements, fixes and reviews (state.json `tier_profile`).
- **Deadlines.** Every plan and milestone has a date. The ETA is a schedule of the remaining tickets (stages that run in parallel, one after the other), shown as one progress bar per milestone and mirrored on Linear.
- **The agents do the maximum themselves.** Planning starts from what they can already do (`bin/access scan`: CLIs logged in, MCP servers, tokens). What a CLI, an MCP tool or an API can do, they do; the owner is asked for access (a login, a token with exact scopes), not for clicks. What only a human can do is listed with the reason, asked in one batch and verified with a command before the first ticket starts; secrets go through `! pbcopyenv NAME`, never the chat.
- **Ask once, decide routine matters immediately.** The planner batches critical choices, access, agent logins and delivery conditions early. The coordinator follows the best supported reversible option, asks an independent reviewer to challenge close calls and logs plan changes. Preserve scope and carry signatures forward when the reviewed output is unchanged. Interrupt only for a critical choice, required approval, login or genuine blocker. Silence never grants authority.
- **Reuse permissions.** Approve external actions and their conditions with the plan. `bin/permit check --session` skips permanent Claude settings for Codex and runtime-launched full-access Claude sessions. Other sessions reuse existing grants and batch required additions. Tool access alone never authorizes publication, purchases or deletion.
- **Logins outlast the run.** `bin/harness logins` shows every account and when its login ends; a run does not start on one that ends first, and the pipeline raises a CRITICAL alert 12 hours before.
- **Pre-mortem.** On the Full lane, before any ticket exists, a frontier model of another vendor is told "we are at the deadline and the project failed: why?". It gives the reasons that are real, however few: no number is asked for. Each reason that would make a KPI fail becomes a guardrail, the cheapest that works: a check, a criterion, a rule, and a ticket only when nothing else can; the others are parked as ideas.
- **Adversarial review.** No model reviews its own work: the implementer of a ticket never reviews it, and the planner's vendor never reviews the plan. Enforced in code. In a Blitz the owner may name the implementers' model among the group reviewers; at least one reviewer is always another model, and a group that only the authors' model could read is named in every status.
- **Measurable and atomic tickets.** One ticket is one concern, about 400 changed lines at most (mechanical lines aside), one commit, with the files it touches declared so parallel tickets never collide. Bigger is split, tiny is grouped.
- **A lane per ticket.** A plan names the lane of every ticket, the fastest that is safe: direct for a small ticket with no risk flag, express for a bigger one, full for a ticket that carries a risk or has no size. A ticket added later gets its lane the same way, and every update of a run proposes what would make it faster.
- **No loose ticket.** Every ticket belongs to a milestone, whoever adds it: the one whose outcome it serves best, or a new one when none fits. A ticket in no milestone has no bar, no KPI and no ETA, so the tools refuse to create one and name any that appears.
- **Model convergence.** A ticket loops implement → review → fix until the reviewer approves. After round 3 the implementer is escalated (a fresh Tier 2 model, or one tier up for a project pinned to Tier 3) instead of looping on the same mistakes. Past round 5 the coordinator investigates the bottleneck, challenges disputed findings and replans within scope. A review counts only if it parses, did not touch the code, and an "approve" carries no blocking finding.
- **Long autonomous sessions.** A run lasts hours with you away. State lives on disk and in Linear, not in the conversation, so a new or compacted session resumes exactly (`/maxxfactory-continue`), and a coordinator that leaves on purpose first writes down what only it knows (`/maxxfactory-handoff`). Every change of plan is logged with its source (`bin/decision`). You are interrupted for a CRITICAL alert, or a decision only you can take. Routine ticks stay internal unless you request updates. Status shows existing waits without repeating the request.
- **Extra credits last.** Credits the owner already holds on an account, and declares (`bin/harness credits`), are used only when a ticket has no healthy model of its tier left, and each use is logged. They never pay for planning. In a Blitz they count like quota for the agents the owner named. Nothing is ever bought.
- **Spend what you pay for, never more.** Inside a tier, models are drawn by the credit left on each subscription, so every plan is used before its reset. Quota resets are reused the minute they happen; credits are never bought.

## Tiers

The default tier table (`DEFAULT_TIER_TABLE` in `bin/maxxfactory_lib.py`, overridable in `models.json`) gives every model a level:

| Tier | Examples | Role |
|---|---|---|
| 0 frontier | Claude Fable and Mythos, Claude Opus 5.6 and later (also Tier 1), GPT-6.3 Astra (`gpt-6.3-astra`, Codex CLI 0.177.1+), Gemini 4 Carbon | planning: the planner session, pre-mortems, plan reviews, milestone reviews; any other role needs explicit scoped owner approval (`--allow-tier0` also required for implementation) |
| 1 flagship | Claude Opus (5.6 and later also hold Tier 0), GPT-6.1 Sol, Gemini 4 Argon, GLM-5.3, Kimi K3, Qwen 3.8 Max, DeepSeek V4 Pro, Muse Spark | coordination; the Express lane (implements a small change, two vendors review its final diff) and the Direct lane (one implements, one other reviews once); implementation, fixes and code reviews of a project on the `max` profile; backup for the plan roles when no Tier 0 is eligible, and backup code reviewer |
| 2 balanced | Claude Sonnet, GPT-6.1 Terra, Gemini 4 Hydrogen, Gemini 3.8 Flash, Grok 4.7 and 4.3, Mistral Large 4 ("Le Chonk", through Vibe), DeepSeek V4.1 Flash, Qwen 3.8 Flash and Plus, GLM-5.3 Flash (paid ids, e.g. OpenCode Go), GLM-5.4 on a Z.ai coding plan (through opencode; about 50% more usage than 5.3 there) | implement and review tickets on the `standard` profile (never the same model on one ticket) |
| 3 fast | Claude Haiku, GPT-6 Luna, Gemini Flash-Lite | implementation, only in a project pinned to it |
| 4 small and free | the free models of opencode and OpenRouter: Poolside Laguna, NVIDIA Nemotron (Super, Ultra, Lightning, Nano), Xiaomi MiMo Flash, Google Gemma 4, Inkling, LongCat, Hy4 Flash, Flint, Ling, ERNIE Flash, Beam, the `-free` ids of DeepSeek and GLM, `openrouter/free`; every Mistral model but Large; Gemini older than 3.5 | trivial tasks only |

A model's tier comes from the first matching row of `DEFAULT_TIER_TABLE`; any model id with `free` in it (`opencode/*-free`, OpenRouter `:free`) is Tier 4 whatever the table says. To trust one above its tier (e.g. a free model you want as a Tier 2 reviewer), set `owner_tier` on its roster entry with your reason: it then keeps its `level`, and `no_implement` limits it to reviews.

Rules enforced in code:

- **Two tiers for one model.** `also` next to `level` (tier table row or roster entry) lets one model plan as Tier 0 and coordinate as Tier 1 in the same session. Its plans are still reviewed by another vendor.
- **Models by phase.** Tier 0 drafts plans and performs adversarial planning reviews; Tier 1 coordinates execution, including a run started from the same planning conversation. Drafting can be delegated while the coordinator stays on Tier 1. A phase-tier departure needs explicit owner approval for this project, model, phase and session. `bin/phase-policy` blocks unapproved transitions; launchers select Tier 1 explicitly. Plan approval and standing technical auto-approval are not tier exceptions. Existing jobs without session metadata are checked at their next interactive resume. See [Models by phase](references/model-phases.md).

- **Roles keep their tier.** A tier out of quota waits for its reset; it never silently falls to another. Two exceptions, both logged: when no Tier 2 reviewer is eligible, the code review falls back to Tier 1; when no Tier 0 model of another vendor than the planner is eligible, a plan role may take Tier 1 only with scoped owner approval (`"plan_tier0": false` restricts candidates but does not approve their use). In a Blitz the agents the owner named replace the tiers of the ticket roles until its end date.
- **Weighted draw.** A role's model is drawn at random among its tier, weighted by credit left, subscription (paid, unconfirmed, free) and an optional per-model `capacity` (overridable per project in `state.json`).
- **Vendor's own CLI.** Anthropic through Claude Code, OpenAI through Codex, Google through Antigravity or the Gemini CLI, Mistral through Vibe, xAI through Grok; other vendors through pi (OpenCode Go) or opencode (free models).
- **No speed variants.** `-fast` variants cost more for the same quality and are refused (Flash and Flash-Lite are families, not speed variants).
- **The coordinator's account is protected.** Detected at run time; models on it run last, for cheap roles only, while it keeps a reserve (30% of the 5-hour window, 20% of the weekly one). `coordinator_as_peer: true` in `models.json` draws it like any other account; the reserve still applies, except for a run on extra credits the owner declared on that account.
- **Coding tools.** Setup, planning, resume and run reconcile automatic updates for installed assistants. The pipeline repeats the check every ten minutes. See /maxxfactory-init for supported installations, user timers and exceptions. Project pins are independent.
- **Latest versions.** `run-model discover --apply` (daily) finds newer model ids, smoke-tests them and switches the roster.

`bin/harness check` shows, per role, the candidates and what is missing.

## Supported harnesses

One JSON adapter per CLI in `harnesses/`. Several logins of one CLI are several accounts, each with its own quota.

| Harness | CLI | Accounts | Quota probe | Token log |
|---|---|---|---|---|
| Claude Code | `claude` | `CLAUDE_CONFIG_DIR` | `/usage` | yes |
| OpenAI Codex | `codex` | `CODEX_HOME` | session logs | yes |
| Google Antigravity | `agy` | one | `/usage` | yes |
| xAI Grok | `grok` | `GROK_HOME` | `/usage` | yes |
| pi (OpenCode Go) | `pi` | `PI_CODING_AGENT_DIR` | OpenCode Go limits | yes |
| opencode | `opencode` | `XDG_DATA_HOME` | OpenCode Go limits (free models: none) | yes |
| Mistral Vibe | `vibe` | one | billing | no |
| Google Gemini CLI | `gemini` | one | none | yes (untested) |

Google models run through Antigravity on a desktop, or through the Gemini CLI, Google's other CLI, where Antigravity does not run (a headless Linux server). The Gemini CLI adapter is new: smoke its models before relying on them. Add any other CLI with a non-interactive mode with `bin/harness new` (see `/maxxfactory-init`).

## Under the hood

- **Pipeline.** `bin/pipeline` moves every in-flight ticket on by itself (implement, rebase, checks, review, next round) in parallel git worktrees; the coordinator only merges approvals (`bin/pipeline merge`), or not even that with `auto_merge`; `auto_start` starts the next unblocked tickets (a new project starts with both on). A ticket whose one blocker has passed its checks starts on a snapshot of that blocker's worktree and is approved only once the blocker is merged. Direct and Express tickets get their Tier 1 implementer and reviewers from the same loop; when no Tier 1 reviewer is eligible, their round is reviewed at once by one Tier 2 reviewer, as a Standard ticket. A new worktree gets `node_modules` as a copy-on-write clone when the lockfiles match.
- **No wasted rounds.** A ticket file unchanged since its milestone's plan review is not plan-reviewed again. Wall time first: every round runs the tests of what the ticket touched plus a smoke set (about 10 minutes), the full suite runs once per release, sharded over every core (`bin/gate`), never per ticket; check durations are recorded and a check over budget is flagged (`SLOW:`, `WARN gate:`); new tests stay proportional to the change and reviewers report test bloat; a blocked or empty round goes to the coordinator before any check or review; reviewers verify the previous findings first and cannot move the goalposts; a ticket still open after round 5 goes to the coordinator for triage, unless its reviews keep converging (hard stop at round 8; both are project settings); `CHECKS:` lines that are not shell commands are refused; hung checks and leaked processes are reaped.
- **Milestones and ETA.** `bin/milestone` and `bin/eta`: one progress bar and ETA per major milestone, synced to Linear. After the bars, `REPLAN:` lines (what is out of step), `ACCELERATE:` lines (what would shorten the run now, with the command) and `ASK OWNER:` lines (direct owner waits only). `bin/eta-guard`, a Claude Code Stop hook installed with the owner's consent, sends back any update that leaves out the bar of an unfinished milestone.
- **Owner actions.** `state.json` stores keyed `owner_actions`. Only requests for access, authorization or human judgment can hold tickets. Unapproved proposals remain optional. Open login alerts stay visible until resolved. Reconcile older free-form notes before presenting them to the owner. See the owner-decision scan in `/maxxfactory-run`.
- **Decision log.** `bin/decision`: every change of plan, with its source, in `PLAN.md`.
- **Alerts.** `bin/alert`: CRITICAL alerts (a vendor out of quota everywhere, a role with no model), also posted on the Linear project.
- **Quota recovery.** `run-model usage --apply` cools down exhausted models until their exact reset; free Codex and Claude weekly resets are claimed automatically (`codex_auto_reset`, `claude_auto_reset`; never a paid option). An account on which the owner declared extra credits can still run ticket work after its quota, last in the draw.
- **Commit attribution.** Human co-authors and sign-offs stay intact. `bin/finish` and `bin/update-push` remove recognized coding-agent co-author lines, including from old ticket trailers and recovered single commits. To enforce this for ordinary Git commits across repositories, run `bin/commit-hooks install` once per machine and repeat after filter updates. This copies the filter to `~/.config/maxxfactory/commit-hooks`. Git versions supporting configured hooks retain repository hooks alongside both message filters. Older versions forward standard hooks to the common Git directory. A repository that overrides `core.hooksPath` on older Git, a tool bypassing hooks or a hosted merge can skip local filtering.
- **Small tickets share a worktree.** When more tickets are ready than places are free, or one needs the files of another, up to five small ones of one area (no risk flag, 600 changed lines together) go to one agent in one worktree, in every lane and in a Blitz: one check run, one review, still one commit per ticket. A ticket that cannot be done leaves and runs alone; the others go on. `pipeline.batch` sets the limit, 1 turns it off.
- **One commit per ticket.** `bin/rebase-wt` brings a worktree onto the project branch head, `bin/finish` commits the ticket as one commit, cherry-picks it onto the project branch and removes the worktree.
- **Free space watched.** Every pass the pipeline measures the repo's disk and every temporary directory (a Linux `/tmp` is often a RAM tmpfs, and when it fills the coordinator cannot run a single command). Below the floor (`pipeline.min_free_gb`, `min_free_percent`) it starts nothing new, lets running work finish, raises a CRITICAL alert, prints `HOLD:` under the run verdict and starts a machine sweep; it resumes by itself.
- **Only live worktrees.** The pipeline scans all related checkouts and worktree roots every hour (`bin/gc`). It archives finished and clean merged idle checkouts, removes generated orphan directories, empty roots and old loose logs, and reports unresolved work. Queued projects, detached anchors, running jobs, locks and paused Git operations stay protected. `bin/clean` previews the same engine; explicit options archive dormant orphan work, verify delivered anchors and clean named untracked scratch directories. Recovery keeps private files, staged changes and commits without changing the user’s index. No script stashes: `git stash list` holds only what a person or a coordinator put there.
- **Worktrees next to the repo.** Every worktree is created in `<repo>-wt`, beside the repo (`bin/pipeline wt`), wherever the repo is now: the path is derived, never recorded, so a moved repo cannot send worktrees to a forgotten folder.
- **CI once, at the end.** The project's PR is a draft for the whole run and no CI run starts on its pushes (one per ticket): the checks in the worktrees are the gate during the run, CI is the gate of the merge. `bin/ci check` and the pipeline alert when a workflow runs anyway.
- **Spotlight off.** `bin/spotlight check` (macOS): agents rewrite thousands of files an hour, and an indexed tree keeps Spotlight busy all day. The folder that holds the repo and its `<repo>-wt` must be excluded: init, plan, plan-more, run and resume all check it; `bin/eta` warns while it is indexed. Init also checks the caches under the home directory (`bin/spotlight caches`: the coding CLIs' state directories, package and build caches) and offers `bin/spotlight exclude`. An excluded folder still sends every write to the Spotlight server: the pipeline removes the build caches a project lists in `pipeline.cache_paths` from idle worktrees, and restarts `mds` when it is overloaded, once the owner allowed it (`bin/spotlight allow-restart`). A worktree holding more than `pipeline.churn_gb` of generated files gives a `REPLAN:` line: the project's checks must write less.
- **Machine sweep.** Once a day the pipeline frees the space that belongs to the machine rather than to one repo (`bin/sweep`, macOS and Linux, one sweep at a time for all projects): download and build caches above 10 GB, leftovers of test tools in the temporary directories, Docker build cache, untagged images and containers of the projects that stopped a week ago, and the finished worktrees of projects whose pipeline does not run. Below the free-space floor it starts at once and ignores the size limit. Whatever a process uses stays, as do named volumes, running containers, containers of other projects and every file in a checkout. Tagged test images (`docker_image_only`) and unnamed volumes (`pipeline.sweep_volumes`) go only when the project says so. `bin/sweep` without options shows the plan.
- **Housekeeping.** `bin/docker-up` / `bin/docker-reap` keep the Docker daemon up and remove dead containers; `bin/bgrun` runs long commands under a stall watchdog.
- **Linear without MCP.** `bin/linear` is a minimal GraphQL client (`LINEAR_API_KEY`, read from the environment, `linear_key_file` or the project's `.env`) for harnesses that have no Linear tools.
- **Several machines.** A project can run on this machine or on a Linux server reached over SSH, and move between them. `bin/remote setup` prepares the server from this machine (packages, a run account that is never root, the roster's CLIs, a copy of maxxfactory, the roster with its home paths rewritten, API-key files, Claude Code settings and MCP servers); `bin/remote login` makes fresh logins there (OAuth logins are never copied: a token refreshed on one machine logs the other out); `bin/remote doctor` lists what is missing (with `--repo`, or in a project, the tracker key is checked in the project and in its copy there; it also says when the maxxfactory copy there differs from this one).
- **Moving a run.** `bin/remote move <repo> --to <server>|local` stops the source and copies the checkout, run state and working ticket checkouts. It leaves clean, merged tickets marked done in place. Cleanup runs separately. Recovery archives in current and earlier state directories stay on their original machine. Installed dependencies, common build caches and `pipeline.move_exclude` patterns stay behind. Tracked source under excluded build paths still travels. A linked checkout brings the shared repository's objects, relevant branches and worktree records.
- **Verified handoff.** The destination blocks starts during transfer. The move repairs Git links, compares the checkout, run state and live inputs with the source, rewrites home paths and checks setup before transferring `run_host`. If interrupted, repeat the same move. Only after it succeeds, use `bin/remote start <repo>` for an interactive coordinator in tmux (`--account <login dir>` selects another login) and `bin/remote attach` to connect. Setup, move and remote start preserve server edits when syncing an existing runtime Git checkout. They fast-forward published revisions and leave independent commits for reconciliation.
- **Interactive coordinators.** Use `bin/remote start <repo>` for Claude Code or add `--cli codex --model <model-id>` for Codex. Both accept `--account <login-dir>`. Reconnect from a terminal with `bin/remote attach --session <name>`. Named sessions match exactly. Every VPS response includes the ready-to-paste SSH command for the active terminal. Retrieve it with `bin/remote link <repo>` or `bin/remote link --session <name>` from the owner’s machine, or `bin/remote link` inside the managed coordinator. In an existing terminal on the host, use `bin/remote coordinate` from the project directory with the same CLI options. Only one coordinator runs per project. It stays available for input while background workers continue. Put optional status views in another window.
- **Nothing personal in the repo.** Roster, accounts and cooldowns live in `~/.config/maxxfactory/`; project state in `<repo>/.maxxfactory/`.

## Commands

The skills are the interface; they call the runtime in `bin/`, which you can also run by hand (the header of each file documents its usage).

| Command | What it does |
|---|---|
| `install.sh [--agents] [--import <models.json>]` | links the skills and creates the user config |
| `bin/tool-updates` | `status` audits coding CLI updates, `apply` repairs settings and user jobs. |
| `bin/harness` | registry of CLIs, accounts and the model roster: `init`, `discover`, `list`, `check`, `logins`, `pools`, `adapters`, `whoami`, `add-model`, `add-account`, `subscription`, `credits` (extra credits the owner declares on an account), `set`, `set-home`, `remove`, `new`, `migrate` |
| `bin/phase-policy` | checks the active model for each phase, records scoped owner tier exceptions and installs the Claude model-switch guard; see [Models by phase](references/model-phases.md) |
| `bin/run-model` | `run` runs one model for one role and prints one JSON line; also `pool`, `whoami`, `smoke`, `discover`, `health`, `reset`, `wait`, `usage`, `status`, `alerts`, `vendor` |
| `bin/pipeline` | the ticket clock (implement, rebase, checks, review, fix rounds): `run`, `wt` (a ticket's worktree, `--on <ISSUE>` to start on an unmerged blocker), `start`, `fix`, `retry`, `merge`, `batch` and `unbatch` (small tickets in one worktree), `status` (first line: the run verdict, `RUN: RUNNING`, `DONE`, `STUCK`, `WAITING ON OWNER` or `STOPPED`), `wait-approval` (the coordinator's wake-up job: approvals, a change of verdict, a tick every 10 minutes) |
| `bin/blitz` | `on`, `off`, `status`: the owner's fast mode for a few days, with one review per group of merged tickets; `retry`, `fix`, `settle` for a stuck group review |
| `bin/mkbrief` | fills the brief of an implementer, reviewer, group reviewer, plan reviewer or diagnosis from `prompts/` |
| `bin/gate` | `session` checks whether a finished run can close. `delivery` verifies commit ancestry and logged deferrals before closure. It also runs tests on a wall-time budget: `ticket` (the tests of what a ticket changed plus the smoke set, 10 min budget), `release` (the full suite once, sharded longest-first over every core under a load cap, shared setup and cache, 20 min budget), `times` (last runs, slowest test files); settings in state.json `gate` |
| `bin/review` | sends one round to one or several reviewers and prints compact verdicts; skips the plan review of a ticket file already reviewed with its milestone |
| `bin/premortem` | pre-mortem of a plan by a frontier model of another vendor (a flagship when none is eligible) |
| `bin/milestone` | milestones in `state.json` and Linear, each with its progress bar and ETA: `list`, `seed`, `add` (a new milestone, or tickets into an existing one; `--dry-run` prints the lane, the ETA of each lane and the Express parts), `parts` (the groups of tickets that are safe for Express), `adopt`, `recompute`, `sync`, `tidy`, `proposed` |
| `bin/milestone lanes` | the lane of every ticket of a plan file (`lanes <file>`), or the queued tickets that could run on a faster lane (`--apply` records them, as a decision) |
| `bin/milestone unfiled`, `file` | no ticket stays outside a milestone: `unfiled [--from-linear]` lists the loose ones (also those created by hand in Linear) with the milestones ranked for each, `file <ISSUE> --into <id>` files one (decision, Linear, state, schedule) |
| `bin/idea` | parks, lists and promotes ideas in the "Ideas (unscheduled)" milestone |
| `bin/eta` | progress bar and ETA of the project (`-v` adds the schedule), from the project's measured ticket durations and corrected by the schedule's own track record; then what to re-plan, what would accelerate the run and which tickets require owner action |
| `bin/eta-guard` | Claude Code Stop hook for visible owner actions, progress bars and one continuation on premature stops by the recorded execution coordinator (`install`, `uninstall`, `status`) |
| `bin/handoff` | hands a run to another coordinator session: `check` lists what must be settled or written down first, `prompt` prints the prompt for the next session (refused while a `BLOCK` line is left), `show` prints the last one |
| `bin/decision` | `actions [--json]` shows current human actions. `request` records the checks made and why only the owner can act. `resolve` clears one request. `pending` lists tracker synchronization work for the coordinator. |
| `bin/state` | locked edits of `.maxxfactory/state.json`; `host` shows, claims or releases the machine the run belongs to |
| `bin/remote` | runs maxxfactory on a server reached over SSH as well: `status` and `none` (the server is proposed once, at init, and the answer recorded), `add`, `setup`, `login`, `doctor`, `env` (clipboard here to `.env` there), `attach` (exact named session), `link` (SSH command), `where`, `stop`, `move`, `start`, `coordinate` (foreground terminal) |
| `bin/alert` | lists, raises and resolves CRITICAL alerts |
| `bin/access` | what the agents can act with: ops CLIs logged in, MCP servers, `.env` variable names; `env NAME...`: where a variable is found, checked before calling it missing |
| `bin/permit` | `check --session` checks whether Claude settings are needed here. `check` audits persistent settings. `suggest`, `add`, `note` and `apply` prepare and apply approved rules. |
| `bin/rebase-wt` | brings a worktree's ticket work onto the project branch head |
| `bin/commit_message.py` | filters a message from stdin or verifies HEAD with `check` |
| `bin/commit-hooks` | `install` enables filtering for this Git user, `status` checks the installation |
| `bin/finish` | commits a ticket as one commit, cherry-picks it onto the project branch, removes the worktree |
| `bin/gc` | collects unused checkouts, generated orphan directories, empty roots, old logs and obsolete legacy runtime stashes (`--dry-run`); protects every related project and running process |
| `bin/sweep` | frees the machine's caches, Docker leftovers and stale temporary files, and collects the worktrees of projects whose pipeline does not run; a plan without `--apply`, `--low` ignores the size limit, `--skip <kinds>` leaves kinds alone |
| `bin/clean` | previews comprehensive cleanup; `--apply`, `--archive-orphans`, `--retire-projects`, `--scratch <path>`, `--within <folder>`, `--archive-dir <path>`, `--keep <path>`; recovery details in `/maxxfactory-clean` |
| `bin/tokens` | tokens consumed per harness and account, from the CLIs' local logs |
| `bin/linear` | minimal Linear GraphQL client (`LINEAR_API_KEY`) for harnesses without Linear tools |
| `bin/codex-reset`, `bin/claude-reset` | claim a free weekly usage reset on one account (never a paid option) |
| `bin/ci` | checks that the project's PR is a draft and that no CI run starts on its pushes before it is ready to merge |
| `bin/spotlight` | checks that Spotlight does not index the folder that holds the repo and its worktrees, nor the caches the agents fill (macOS); `exclude` prints the `sudo` command that adds folders to Search Privacy; `load` reports a Spotlight server process the run overloads, `restart` restarts `mds` without a password once the owner allowed it with `allow-restart` |
| `bin/update-push` | commits only the verified runtime update files, pushes to the current branch’s upstream and verifies its commit ID. Use `--check` to inspect the upstream without writing |
| `bin/leak` | checks that a change to maxxfactory itself carries nothing private (`/maxxfactory-update`) |
| `bin/docker-up`, `bin/docker-reap` | start the Docker daemon when it is stopped; remove dead containers (`--stopped`: never a running one) |
| `bin/bgrun` | runs a long command under a stall watchdog; `ls`, `stop <name|all>` |
| `tests/selftest.sh` | behavioural suite against a fake harness (no quota spent) |

## Install

```bash
git clone https://github.com/iCarossio/maxxfactory
cd maxxfactory && ./install.sh
```

`install.sh` symlinks the eleven skills into `~/.claude/skills` (`--agents` also links them into `~/.agents/skills`, for other harnesses that read the Agent Skills layout) and creates `~/.config/maxxfactory/` (`--import <models.json>` starts from an existing roster).

The links are absolute paths into this clone. **If you move or rename the clone, run `./install.sh` again**: the old links dangle and the skills (`/maxxfactory-continue` and the others) silently disappear from Claude Code.

Then run `/maxxfactory-init`. Requires Python 3.9+, git, a Linear workspace, and the model CLIs you want to use, logged in. On macOS, keep your repos in one folder (not directly in your home directory) and exclude that folder from Spotlight (System Settings > Spotlight > Search Privacy); `bin/spotlight check` verifies it.

The configuration lives in `~/.config/maxxfactory/`. Use `MAXXFACTORY_CONFIG_DIR` to select another directory. Move an existing roster and its private files together before upgrading. Keep a link at the previous path while any saved key paths still depend on it.

New runs use `.maxxfactory/` and `maxxfactory/<NAME>`. For an earlier private state directory, `bin/state migrate` moves idle state and preserves paths used by existing briefs. Set `MAXXFACTORY_PREVIOUS_NAMESPACE` to the earlier directory name without the leading dot only when disambiguating a migration or explicitly including its ticket branch prefix in cleanup.

## Passing a secret to a session

An agent often needs a token (an API key for the app under test, `LINEAR_API_KEY`, ...). Pasting it in the chat puts it in the conversation and in the logs. `pbcopyenv` writes it from the clipboard straight into the project's `.env` instead: copy the secret, then type in the session, with the `!` prefix that runs a shell command:

```
! pbcopyenv MY_SUPER_TOKEN_NAME
```

That appends `MY_SUPER_TOKEN_NAME=<clipboard>` to `.env` in the current folder (created if missing, readable by you only) and prints only `pbcopyenv: added MY_SUPER_TOKEN_NAME to <path>`, never the value. It refuses an empty or multi-line clipboard and warns when the name is already in the file. Keep `.env` in `.gitignore`.

The clipboard is read with `pbpaste` on macOS, and with `wl-paste`, `xclip` or `xsel` on a Linux desktop. Where no clipboard command works (a Linux server, an SSH session), it asks for the value in the terminal without echoing it; from a `!` command there is no terminal, so it writes nothing and prints the line to run in a terminal of that machine (`cd <folder of the .env> && pbcopyenv NAME`). From your own machine, `bin/remote env NAME --repo <repo>` also sends your clipboard to `<repo>/.env` on a registered server, never printed.

`/maxxfactory-init` offers to install it. By hand (zsh, macOS or Linux), from the clone, then open a new terminal and a new session:

```bash
echo "source $PWD/shell/pbcopyenv.zsh" >> ~/.zshrc
```

## Layout

```
skills/      one SKILL.md per skill
bin/         shared runtime (run-model, pipeline, review, premortem, milestone, eta, tokens, harness, gc, ...)
harnesses/   one JSON adapter per CLI
prompts/     briefs for implementers, reviewers and the pre-mortem
templates/   example roster, state, plan and ticket
references/  lessons from real runs
tests/       behavioural suite against a fake harness (no quota spent)
shell/       pbcopyenv, a zsh helper that puts a secret from the clipboard (or a hidden prompt) into .env
```

## License

MIT
