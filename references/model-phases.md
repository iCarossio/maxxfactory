# Models by phase

Default policy (2026-12-19): Tier 0 drafts plans and performs adversarial planning reviews; Tier 1 coordinates execution. Implementation uses Tier 1 for Direct/Express or an approved max profile, and Tier 2 for Standard/Full. Existing explicitly pinned Tier 3 settings remain readable. Preserve independent reviewers, quota reserves and account exclusions.

**A model may hold two tiers (2026-12-22).** A tier table row or a roster entry adds `also` to its `level`: Claude Opus 5.6 and later are Tier 1 and also Tier 0. Such a model passes the planning and the coordinate check in the same session, without a switch or an exception, and is drawn for both kinds of role. Still run and record each check at its phase boundary. Independence does not change: the plan's reviewers come from another vendor than its author. `bin/harness set <key> also 0` gives an entry a second tier, `also ""` leaves it only its `level`.

## Entry and handoff

At every plan, plan-more, run, continue, replacement and context resume, identify the actual current model, rather than every model on its account. Run `bin/phase-policy session` for the session ID. If the harness does not expose a session ID and its CLI process cannot be identified, use its actual ID in `MAXXFACTORY_SESSION_ID` on subsequent commands. Never use a project-wide constant. Record the current roster key or exact model ID:

```sh
bin/phase-policy check --phase planning --model <current-model> --record
bin/phase-policy check --phase coordinate --model <current-model> --record
```

Use the first command only for a session doing planning itself. A Tier 1 coordinator can remain on Tier 1 and delegate drafts to Tier 0:

```sh
bin/run-model run plan <planning-brief.md> <draft-output.md> --cwd <repo>
```

The brief names the scope and output paths, requires repository research, and forbids implementation, ticket creation, purchases or outward actions. Read the resulting model key and use it as `--planner` for `bin/premortem`. For subsequent plan reviews use state.json `planner`, which the drafting runner records, rather than the Tier 1 coordinator's key. Existing projects without `planner` retain the legacy `coordinator` fallback. When planning begins before state.json exists, pass the draft result's model as the planner explicitly and preserve it when initializing state.

A harness subagent may draft on an explicit Tier 0 model instead. Record its exact roster identity with `bin/state set planner '"<draft-author-key>"'`; route adversarial reviews through the runner so its vendor and underlying identity remain excluded. Do not select a subagent's inherited/default model without checking its tier. A Tier 0 planning session is also valid, but its permission ends at the phase boundary (a model that also holds Tier 1 passes the next check on its own).

Before a planning session begins implementation coordination, run the coordinate check. Exit 2 means STOP: switch to Tier 1 (`/model` where supported), hand off to a verified interactive Tier 1 coordinator, or ask the owner whether to continue this session on the named expensive model. A request to implement in the same session is not that approval. While blocked, status, handoff and launching a Tier 1 replacement are allowed; dispatch, retries and merges are not. Recheck after switching model. `remote coordinate` and `remote start` select an explicit healthy Tier 1 model instead of inheriting a CLI default.

Install the Claude Code guard with `bin/phase-policy install` when runtime hooks are authorized. Init, run and continue include this installation with runtime permission setup. It adds a Bash PreToolUse hook that reads the latest assistant model in the current transcript and blocks implementation dispatch from an unapproved non-Tier-1 session. This catches `/model` changes that an inherited environment cannot see. Other harnesses use the entry check and inherited/recorded session identity; rerun the check after every model switch. The pipeline, direct finisher and worker runner enforce the same policy for identified sessions. Old unattended jobs without session metadata keep running until their next interactive resume; upgrading the runtime does not migrate project state or stop them.

## Explicit exceptions

When Tier 0 planning is unavailable, excluded or temporarily exhausted, report why and ask whether to wait or use a named Tier 1 planner/reviewer. The legacy `plan_tier0: false` setting alone is not consent. The runner never spends a lower-tier planning call without approval. Ordinary fallback within Tier 0 remains automatic. Keep approved Direct/Express review omissions unchanged; do not buy a planning review for work whose lane skips it.

Only after the owner explicitly approves the particular departure, quote that answer:

```sh
bin/phase-policy approve --phase coordinate --model <current-model> --session <current-session-id> --owner-approval '<explicit answer to the tier question>'
```

Use `--phase planning` for a lower-tier planner or planning reviewer, or `--phase implementation` for an explicitly requested Tier 0 implementer (the runner also requires `--allow-tier0`). Approval binds the project, session, phase, underlying model and tier. A new session, another model or another phase needs a new approval. The evidence stays in the project's private `model-policy.json`; recording a quote does not authenticate its author. Never invent or infer the answer. Plan approval, technical sign-offs, automatic recommendations, standing auto-approval and a request to start work cannot supply tier-exception approval. Tier 0 planning permission cannot authorize coordination by a model that holds only Tier 0.

A Blitz (`bin/blitz on`, 2026-12-23) is the one approval that covers several sessions: the owner's quoted words name the agents, the reviewers and an end date, and until that date the named roster keys may take the ticket roles and the group reviews whatever their tier, without `--allow-tier0`. It covers no other model and no other phase: coordination still needs a Tier 1 session, and new milestones keep their pre-mortem and plan review rules. At the end date it stops by itself.

If the owner declines or has not answered, remain blocked. Neither a timeout nor a routine autonomous decision can approve a model-cost exception. For an approval of the current session, rerun the check and record that session. For an approved delegated planner or reviewer, retry its runner instead; do not record a reviewer as the draft author or pretend its model is the coordinating session. Planning fallbacks retain their existing audit log, but now require this evidence before any CLI is launched. The planner and its adversarial reviewer remain independent even under an exception.
