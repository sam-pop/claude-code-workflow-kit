# Triage and work rules

Pre-committed rules for agents and people. They decide priority, intake and flow so that each case is not argued from scratch. Change them by pull request; the owner approves. Strategy and milestones: `docs/ROADMAP.md`. Live backlog: the {{BOARD_NAME}} board. Numbers such as the work-in-progress cap live in `project.config.yml`.

## Priority

| Label | Meaning | Where it goes |
|---|---|---|
| `P0` | Production broken, live data loss or a security exposure, or a blocker for the current milestone | Act now; tell the owner immediately |
| `P1` | Required for an exit criterion of the current milestone | Current milestone |
| `P2` | Needed for the next milestone, or a real user-facing bug or hardening not tied to it | Next milestone or Later |
| `P3` | Everything else | Later |

P0 is rare. Nothing becomes P1 unless it maps to a named exit criterion in `docs/ROADMAP.md`.

## Intake gate

New work enters as an issue labelled `triage`, whoever creates it: the owner, an agent, a reviewer or a session working on something else. A list produced by a review or a plan is input to this gate, not a substitute for it. Before an issue leaves Triage:

1. It maps to an exit criterion, or it is P0, or it waits in Later.
2. It does not contradict `docs/decisions.md`. A conflict becomes a `needs-owner` question in `docs/open.md`, not work.
3. It is not already covered by an open issue (search first; close duplicates with a link).
4. It has one `area:*` label, a type (`bug`, `enhancement`, `tech-debt`, `documentation`), a priority and an effort (S, M, L).

Before acting on a `needs-owner` issue, confirm it is still needed (not already done) and still matches `docs/decisions.md`.

## Labels

- `needs-owner`: only the owner can do it (an account, a console, a legal question, a decision). Never `blocked` for this.
- `blocked`: waiting on something outside the repo (upstream, a vendor).
- `discovered`: found while working on something else.
- `parked`: deliberately not now, kept for the record.
- `triage`: not yet triaged.
- `lesson`: something went wrong, or nearly did; see Learning loop.

## Status flow (board)

Triage → Next → In progress → In review → Done, with Blocked and Parked on the side. "Done" means merged to the base branch and verified, not "pull request opened". Verified: the pull request's checks and reviews passed, and any manual check its description names was run. An issue finished by its merge closes at merge (`Closes #<n>`); an issue that needs a later step (a release, a flag switch-on, a phase) uses `Refs #<n>` and closes when its own acceptance checks pass.

## Work in progress

- At most `wip_cap` pieces of work in progress at once (the number is in `project.config.yml`), plus review. The owner's review time is the real limit.
- One writer per worktree; a second agent in the same worktree only reviews.
- Nobody commits on the base branch. Branches carry the issue number: `<type>/<issue>-<slug>`.
- Start issues of the current milestone first; finish (merge) before starting more.

## Merge queue

- One pull request merges at a time, rebased on the current base branch, with the project's checks and CI green on the latest commit. "Mergeable" only means no conflicts; never merge while CI is queued or running.
- The owner decides what merges and when; agents do not merge.

## Prod checks ride the release

- The first line of every pull request body is `Prod check: <steps>` or `Prod check: none — <why>`, and the text appears nowhere else in the body. Steps are read-only or use a QA account. No line, no merge.
- Before a release deploys, `scripts/roadmap/release-prod-checks.sh <last fully verified release>` collects the checks; exit 1 stops the release. Run each check after the release's own verify step and before releasing the deploy lock, and report one line per check.
- The base is the last release whose checks all passed, so a failed release carries its checks forward. A change shipped dark moves its check to the issue that switches it on.

## Session flow

One session works one issue, from start to Done, then stops; the next issue starts in a new session.

1. **Start.** The first reply says `Session: #<n> — scope: <the issue's ask in one line>`. Work outside that scope becomes a `triage,discovered` issue, or a new session if the owner wants it now.
2. **Every fix after a review gets a delta.** Run `scripts/cross-review.sh delta <reviewed sha> <fixed sha>` and decide pass or fail by the Delta rule in `docs/rollout.md` (Review seats), from the per-finding lines; fill in the pull request's `## Review record`.
3. **Paperwork rides the pull request.** Review reports and any `docs/decisions.md` entry are committed on the pull request's branch before merge, so the merge leaves nothing behind. A commit that adds only paperwork needs green checks, not another review.
4. **Finish.** At Done the report opens with `🏁 #<n> done — good place to stop.`, then three lines: proof (merge commit, checks, prod checks run), follow-ups filed as issues, and the next board item. In the same turn, update and close the issue. Then stop. A finished phase says `⏸ #<n> phase N done (PR #<m>); next: …` instead.
5. **Closes or Refs.** `Closes #<n>` only when the merge finishes the issue; `Refs #<n>` for a release, a flag switch-on, a production operation or a phase.

## Shared resources (one owner at a time)

{{SHARED_RESOURCES: the things two pieces of work must not change at once, for example database schema, deploy configuration, third-party account settings, test ports.}}

The issue that changes one says so; a second piece of work touching the same resource waits.

## Escalate to the owner

Anything that changes milestone scope or dates, crosses another piece of work's files or shared resources, touches billing, authentication or data deletion in production, or contradicts a decision.

## Learning loop

Every lesson changes the system; a lesson only written down is not done.

1. **Capture** each miss or near miss when it happens, as an issue labelled `lesson`: what happened, what it cost or nearly cost, why the system allowed it, a proposed fix. Anyone opens them.
2. **Promote** at the weekly review to the strongest practical form: an automated check (script, hook, test) beats a rule (this file or the project's instructions), which beats a note.
3. **Close** the lesson with a link to the change that promoted it.
4. **Escalate repeats.** A lesson that happens again moves up one level. A second cleanup of the same mess becomes a bug issue, never a third cleanup.

## Measures and the stop rule

Weekly: merged pull requests, median time from opening to merge, rework (reverts and reopened issues), the owner's minutes per day on the loop, lessons opened and lessons that repeated. Baseline: the two weeks before {{START_DATE}}. If merged pull requests per week do not beat the baseline after two weeks on the board, drop to two parallel pieces of work.
