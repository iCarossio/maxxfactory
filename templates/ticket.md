# <Ticket title>

<The Linear description rewritten as precise instructions for a cheap implementer: exact inputs (files, formats, counts),
the architecture decision when the ticket shapes the project, what not to touch (files owned by parallel tickets, read-only data,
shared docs), its own port and container name if it starts a server, and the notes of the tickets it builds on (docs/notes/<ISSUE>.md).>

CHECKS: <command && command>
CHECKS_FAST: <optional: what each round runs, about 10 min at most: the tests of what this ticket touches + the smoke set (e.g. `<bin>/gate ticket`); else state.json checks_fast. The full suite never runs per ticket: once per release (`<bin>/gate release`)>
Touches: `<path>`, `<path>` <the files or folders this ticket may change; parallel tickets must not overlap. An implementer that needs another file asks for it and the pipeline grants it when no ticket in flight owns it. A file that must never be granted goes on its own line: "Do not touch: `<path>`">

**Acceptance**
- <criterion verifiable by the CHECKS line or a named test>
- <criterion>

**Look** (tickets that change something a user sees; do not remove)
- References to match: <images under .maxxfactory/plan/refs/>
- Look criteria on realistic data: <e.g. one line per row <= 52 px, no raw ids or markup, no clipping, empty/loading/error states>
- Full-page screenshots at desktop and phone widths in docs/notes/<ISSUE>/, next to the references. Working but ugly is not done.

**Guardrails from the pre-mortem** (do not remove)
- <guardrail text, with the pre-mortem reason id it comes from>

COMMON RULES
- Never copy expected outputs, fixtures or snapshots into the product; never hard-code test answers; never ship test-only code.
- Fix causes in shared code (generators, engines), not in generated files.
- Do not weaken tests, thresholds or baselines.
- Test budget: the fewest tests that pin the behaviour changed, parametrized rather than copied; no bulk or near-duplicate tests.
- New dependencies: the latest stable release that installs on the project's pinned runtime; never pin an older version without a written reason in docs/notes/<ISSUE>.md.
- Write notes for later tickets in docs/notes/<ISSUE>.md, never in shared docs (parallel tickets).

Coordinator decision: <appended after each review round for every dispute settled, so later reviewers don't raise it again>
