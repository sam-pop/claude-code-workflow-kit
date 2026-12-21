# Open items

The single list of things not yet decided. Every item has an ID; other documents and code comments refer to the ID instead of restating the question. Agents design around these items and flag them; the named owner decides.

When an item is decided, record it in `decisions.md` with "(was Oxx)" and delete it here. When a new question comes up, add it here rather than inline in another doc. `scripts/check.sh doctor` warns when an item is past its decide-by date and fails above 15 items, so the list stays short enough to act on.

Format: `- **Oxx** (opened YYYY-MM-DD, decide by YYYY-MM-DD, owner) — the question. Blocks: what.`

## Engineering

- **O1** (opened 2026-12-06, decide by 2027-01-08, owner) — after the two-week both-on-High comparison, does Antigravity complement Codex (keep fallback or both) or replace it (antigravity first, or codex off)? Evidence: `review-stats.sh` block rate and fixed findings per provider. Blocks: whether codex or antigravity comes first in the kit's default `CROSS_REVIEW_ORDER` (agy's model was decided on 2026-12-20, #40).
