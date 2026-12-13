#!/usr/bin/env bats
# template/.claude/optional/review-stats.sh (metrics extra): the review log stats doctor.sh printed
# before 1.6, now printed by doctor only while the extra is on.

# shellcheck disable=SC2153  # KIT and TARGET are set by helpers.bash
load helpers

setup() {
  isolate
  installed_target
  cd "$TARGET" || exit 1
  extras_on metrics
  mkdir -p docs/reviews
}

@test "codex report stats read every report, including a file name with a space" {
  printf -- '- [x] [90] fixed\n' >docs/reviews/2026-01-01-000000-abc-codex.md
  printf -- '- [x] [80] a dismissed: noise\n' >"docs/reviews/2026-01-02 copy-abc-codex.md"
  printf -- '- [ ] [90] open\n' >docs/reviews/2026-01-01-000000-abc-review.md
  run scripts/review-stats.sh
  assert_success
  assert_output --partial "codex (30d): reports 2 fixed 1 dismissed 1 verdicts 0"
}

@test "review stats count incomplete reports and unverified quotes" {
  printf -- '- [ ] [90] a\nstatus: incomplete (missing: ### Coverage)\nquotes: 1 verified, 2 unverified, 0 unquoted\n' >docs/reviews/2026-01-01-000000-abc-review.md
  printf -- '- [ ] [90] b\nstatus: complete\nquotes: 0 verified, 1 unverified, 1 unquoted\n' >docs/reviews/2026-01-02-000000-abc-review.md
  run scripts/review-stats.sh
  assert_output --partial "unmarked: 2  incomplete: 1  unverified quotes: 3"
}

@test "the review stats count only reports from the last 30 days (M6)" {
  printf -- '- [ ] [90] a\n' >docs/reviews/2020-01-01-000000-abc-review.md
  printf -- '- [ ] [90] b\n' >docs/reviews/2026-01-01-000000-abc-review.md
  touch -t 202001010000 docs/reviews/2020-01-01-000000-abc-review.md
  run scripts/review-stats.sh
  assert_output --partial "reviews (30d): 1 "
}

@test "no reports: prints nothing and exits 0, also without docs/reviews/" {
  run scripts/review-stats.sh
  assert_success
  assert_output ""
  rm -rf docs/reviews
  run scripts/review-stats.sh
  assert_success
  assert_output ""
}

@test "agreement rate and repeated dismissals; exit 0 even when the last count is zero" {
  printf -- '- [x] [90] a dismissed: style nit\n- [x] [80] b dismissed: style nit\n' >docs/reviews/2026-01-01-000000-abc-review.md
  run scripts/review-stats.sh
  assert_success
  assert_output --partial "agreement rate: 0%"
  assert_output --partial "promote to false-positives?  2 dismissed: style nit"
}

@test "Codex plan reviews count with Codex reports, not as reviews" {
  printf -- '- [x] [90] fixed\n' >docs/reviews/2026-01-01-000000-abc-codex-plan.md
  run scripts/review-stats.sh
  assert_output "codex (30d): reports 1 fixed 1 dismissed 0 verdicts 0"
}

@test "antigravity reports have their own line with verdicts and a block rate; plan reviews carry no verdict" {
  printf -- '- [x] [90] fixed\nVERDICT: BLOCK\n' >docs/reviews/2026-01-01-000000-abc-antigravity.md
  printf -- '- [x] [80] a dismissed: noise\nVERDICT: MERGE\n' >docs/reviews/2026-01-02-000000-abc-antigravity.md
  printf -- '- [x] [90] fixed\n' >docs/reviews/2026-01-03-000000-abc-antigravity-plan.md
  run scripts/review-stats.sh
  assert_output "antigravity (30d): reports 3 fixed 2 dismissed 1 verdicts 2 block 1 (50%)"
}

@test "a cross report counts per provider block, the seat verdict is nobody's, and Claude review counts exclude it" {
  cat >docs/reviews/2026-01-01-000000-abc-cross.md <<'EOF'
## Cross review: high main..worktree — both — commit abc
seat: both

## Codex review: high main..worktree — gpt-6.1-sol/high — commit abc
- [x] [90] fixed in codex
VERDICT: NEEDS FIXES

## Antigravity review: high main..worktree — agy-default/high — commit abc
- [x] [90] fixed in agy
- [x] [80] dismissed: noise
VERDICT: BLOCK

## Seat verdict
codex: NEEDS FIXES · antigravity: BLOCK (the stricter counts)
- [x] [90] a line after the seat verdict, counted for nobody
VERDICT: BLOCK
EOF
  printf -- '- [ ] [90] open\n' >docs/reviews/2026-01-01-000000-abc-review.md
  run scripts/review-stats.sh
  assert_line "reviews (30d): 1  findings fixed: 0  dismissed: 0  unmarked: 1  incomplete: 0  unverified quotes: 0"
  assert_line "codex (30d): reports 1 fixed 1 dismissed 0 verdicts 1 block 0 (0%)"
  assert_line "antigravity (30d): reports 1 fixed 1 dismissed 1 verdicts 1 block 1 (100%)"
}

@test "a diff-owed record is open until a later non-plan report of the same commit exists" {
  printf '## Cross review owed: high main..worktree — commit abc1234\n' >docs/reviews/2026-01-01-000000-abc1234-owed.md
  printf '## Cross review owed: release v1.8..HEAD — commit def5678\n' >docs/reviews/2026-01-01-000000-def5678-owed.md
  run scripts/review-stats.sh
  assert_output "cross-review owed (30d): 2 open 2"
  printf -- 'VERDICT: MERGE\n' >docs/reviews/2026-01-02-000000-abc1234-antigravity.md
  printf -- 'VERDICT: MERGE\n' >docs/reviews/2025-12-31-000000-def5678-codex.md
  run scripts/review-stats.sh
  assert_line "cross-review owed (30d): 2 open 1"
}

@test "a plan-owed record closes only on a later plan report of the same commit (codex-plan, antigravity-plan, cross-plan), not on a diff report" {
  for sha in aaaa1111 bbbb2222 cccc3333; do
    printf '## Cross review owed: docs/plan.md — commit %s\n' "$sha" >"docs/reviews/2026-01-01-000000-$sha-owed.md"
  done
  run scripts/review-stats.sh
  assert_output "cross-review owed (30d): 3 open 3"
  for sha in aaaa1111 bbbb2222 cccc3333; do
    printf -- 'VERDICT: MERGE\n' >"docs/reviews/2026-01-02-000000-$sha-codex.md"
  done
  printf -- 'VERDICT: MERGE\n' >docs/reviews/2026-01-02-000001-aaaa1111-cross.md
  run scripts/review-stats.sh
  assert_line "cross-review owed (30d): 3 open 3"
  printf -- '- [ ] [90] a\n' >docs/reviews/2026-01-03-000000-aaaa1111-codex-plan.md
  printf -- '- [ ] [90] a\n' >docs/reviews/2026-01-03-000000-bbbb2222-antigravity-plan.md
  printf -- '- [ ] [90] a\n' >docs/reviews/2026-01-03-000000-cccc3333-cross-plan.md
  run scripts/review-stats.sh
  assert_line "cross-review owed (30d): 3 open 0"
}

@test "a diff-owed record is not closed by a later plan report of the same commit" {
  printf '## Cross review owed: high main..worktree — commit abc1234\n' >docs/reviews/2026-01-01-000000-abc1234-owed.md
  for k in codex-plan antigravity-plan cross-plan; do
    printf -- '- [ ] [90] a\n' >"docs/reviews/2026-01-02-000000-abc1234-$k.md"
  done
  run scripts/review-stats.sh
  assert_line "cross-review owed (30d): 1 open 1"
}

@test "a codex block in a cross report keeps its own ## Findings subsection: only a provider header, the seat verdict or ## Cross ends a block" {
  cat >docs/reviews/2026-01-01-000000-abc-cross.md <<'EOF'
## Cross review: high main..worktree — both — commit abc
seat: both

## Codex review: high main..worktree — gpt-6.1-sol/high — commit abc

## Findings
- [x] [90] fixed in codex
- [x] [80] dismissed: noise
VERDICT: BLOCK

## Antigravity review: high main..worktree — agy-default/high — commit abc
- [x] [90] fixed in agy
VERDICT: MERGE

## Seat verdict
codex: BLOCK · antigravity: MERGE (the stricter counts)
VERDICT: BLOCK
EOF
  run scripts/review-stats.sh
  assert_line "codex (30d): reports 1 fixed 1 dismissed 1 verdicts 1 block 1 (100%)"
  assert_line "antigravity (30d): reports 1 fixed 1 dismissed 0 verdicts 1 block 0 (0%)"
}
