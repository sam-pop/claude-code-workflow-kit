# Decisions

Decisions only. One line each, newest first, dated. No analysis, no options considered, no open items (those are in `open.md`). When an open item is decided, add it here with its ID and remove it from `open.md`.

Format: `- YYYY-MM-DD (was Oxx) — the decision, stated so it can be checked against the code.`

## Engineering

- {{YYYY-MM-DD}} — Stack: {{language/framework/runtime}}. Hosting: {{where}}. Database: {{which}}.
- {{YYYY-MM-DD}} — {{e.g. "All verification goes through `scripts/check.sh`; agents never run raw tool commands."}}
- {{YYYY-MM-DD}} — Extras on: {{none | codex, antigravity, profiles, verify-review, metrics}} (scripts/extras.sh). Model profile, when profiles is on: {{lite | standard | max}} (scripts/set-models.sh). Cross-review, when codex or antigravity is on: {{High-risk diffs, each release range and the plan text leave for OpenAI (codex) or Google (antigravity); provider order and mode (`CROSS_REVIEW_ORDER`, `CROSS_REVIEW_MODE`, `CROSS_REVIEW_HIGH_BOTH_UNTIL`); not available on Review-only}}.

## Product

<!-- kit: only if a product owner's decisions are recorded separately from engineering. Delete the section otherwise. -->

- {{YYYY-MM-DD}} — {{decision}}

## Retired

<!-- kit: decisions that were reversed. Keep the original line and add "(reversed YYYY-MM-DD, see …)". History is useful; deletion is not. -->
