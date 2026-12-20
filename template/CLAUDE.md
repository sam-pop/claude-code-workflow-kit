# {{PROJECT_NAME}}

{{ONE_SENTENCE_DESCRIPTION}}

The main session reads `docs/open.md` first. Items in `docs/open.md` are the owner's to decide: design around them and flag them. When one is decided, record it in `docs/decisions.md` and remove it from `docs/open.md`.

## Stack

{{STACK: language, framework, runtime version, package manager, database, hosting. One line each.}}

## Commands

Verify through `scripts/check.sh`, so every agent, hook and CI run checks the same thing.

```bash
scripts/check.sh lint      # format + lint + type-check
scripts/check.sh test      # unit and integration tests
scripts/check.sh build     # production build
scripts/check.sh security  # secret scan, dependency audit, SAST
scripts/check.sh doctor    # kit hygiene
scripts/check.sh all       # everything
```

Run locally: {{DEV_COMMAND}}

## Layout

| Path | Contents |
|---|---|
| {{path}} | {{what lives here}} |
<!-- kit: one row per top-level folder that matters. Point to deeper docs rather than describing internals here. -->

## Rules

Full rules: `docs/conventions.md`. The short version:

- {{RULE_1: e.g. "Data access goes through the repository layer; handlers call the domain."}}
- {{RULE_2}}
- {{RULE_3}}
<!-- kit: five to eight lines, each a rule phrased as what to do. -->

## Workflow

Run agents in the foreground, one at a time, and wait for each report before starting the next.

1. **Small fix** (1–2 files, obvious, reversible): make the change in the main session, run `scripts/check.sh all`, then the review seat for its tier (step 4).
2. **Larger change** (3+ files, a migration, or the owner asks): the **planner** agent; it states the risk tier (`docs/rollout.md`, Risk tiers), and you confirm the tier with the owner. Put its Questions to the owner in one round, each with its recommended answer, and wait. Then the **writer** agent with the confirmed blueprint, then the review seat for its tier (step 4).
3. **Before a release**, and quarterly: the **security-auditor** agent. Critical and High findings block the release; an unreproduced one blocks until the owner rules on it on the saved report; note the served model (from `/tasks`) on the saved report.
4. Report the reviewer's findings and what was done with each before committing. Pushing and merging are the owner's. Route reviews by risk tier (`docs/rollout.md`, Review seats).

Agents brief each other through the delegation prompt: name the change, the files, the blueprint if any and the base branch.

Extras that are on (`scripts/extras.sh status`) add rules: follow each one's section in `docs/rollout.md`, Extras. With **profiles** on, its risk tiers and writer ladder authorise passing the Agent tool's `effort` parameter, never `model` (one exception: `docs/rollout.md`, Review seats), and the rung and risk tier go in each writer and reviewer prompt. With **codex** or **antigravity** on, the cross-reviewer's plan review runs on the planner's blueprint before the owner's question round; its exit 6 means cross-review owed (`docs/rollout.md`, Extras, Cross-review seat). With **roadmap** on, every piece of work starts from a GitHub issue; read `docs/rollout.md`, Extras, roadmap, once per session.

## Recording

- Decisions → `docs/decisions.md`, dated.
- Open items → `docs/open.md`, with an ID (`Oxx`), an opened date, a decide-by date and an owner.
- {{PRIVACY_RULE, if any: e.g. "Tracked files hold no customer names, keys or sample data."}}

## Environment

{{ENVIRONMENT: secrets file name and how to get it, required local services, anything that fails silently without setup.}}
