#!/usr/bin/env bats
# template/scripts/verify-review.sh: sections, quotes and coverage of a saved review.

# shellcheck disable=SC2153  # KIT and TARGET are set by helpers.bash
load helpers

setup() {
  isolate
  installed_target
  cd "$TARGET" || exit 1
  extras_on verify-review
  mkdir -p src
  printf '%s\n' "line one" "line two" "const total = items.reduce((a, b) => a + b, 0);" "line four" \
    "line five" "line six" "line seven" "line eight" "line nine" "line ten" >src/app.js
  echo "old helper" >src/old.js
  git add -A && git commit -qm base
  git checkout -q -b feature
  sed -i.bak 's/line four/line 4 changed/' src/app.js && rm -f src/app.js.bak
  git rm -q src/old.js
  git commit -qm change
  REPORT=docs/reviews/2026-01-01-000000-abc-review.md
  mkdir -p docs/reviews
}

# report <findings block> [coverage block] [kind]: a complete report with the given parts.
report() {
  local cov="${2:-read: src/app.js, src/old.js}"
  {
    case "${3:-}" in
      codex) echo "## Codex review: high main..worktree" ;;
      antigravity) echo "## Antigravity review: high main..worktree" ;;
      cross) echo "## Cross review: high main..worktree" ;;
      *) echo "## Review: change" ;;
    esac
    echo
    echo "### Summary"
    echo "ok"
    if [[ -z "${3:-}" ]]; then printf '\n### Run\ntier: Medium\n'; fi
    printf '\n### Checks\nlint: 0\n\n### Standards\n%s\n\n### Spec\n\n### Considered, below threshold\n\n### Not reviewed\nnone\n\n### Coverage\n%s\n' "$1" "$cov"
  } >"$REPORT"
}

verify() { scripts/verify-review.sh "$REPORT"; }

@test "an exact quote is verified; complete and covered exits 0" {
  report $'- [ ] [90] `src/app.js:3` — wrong\n  > const total = items.reduce((a, b) => a + b, 0);'
  run verify
  assert_success
  assert_line "### Verification"
  assert_line "status: complete"
  assert_line "quotes: 1 verified, 0 unverified, 0 unquoted"
  assert_line "coverage: 2 changed files, 0 not in ### Coverage"
  assert_line --regexp '^checked: .* · base: main@[0-9a-f]{7} · scripts/verify-review.sh$'
}

@test "an altered quote is unverified and exits 1" {
  report $'- [ ] [92] src/app.js:3 — wrong\n  > const total = items.reduce((a, b) => a * b, 0);'
  run verify
  assert_failure 1
  assert_line "quotes: 0 verified, 1 unverified, 0 unquoted"
  assert_line "- unverified [92] src/app.js:3 — quote not found within ±3 lines"
}

@test "an elided quote is verified when its parts appear in order" {
  report $'- [ ] [90] src/app.js:3 — wrong\n  > const total = … a + b, 0);'
  run verify
  assert_success
  report $'- [ ] [90] src/app.js:3 — wrong\n  > a + b, 0); ... const total'
  run verify
  assert_failure 1
}

@test "a quote of a removed line is verified (removed)" {
  report $'- [ ] [90] src/old.js:1 — deleted helper still used\n  > (removed) old helper'
  run verify
  assert_success
  assert_line "quotes: 1 verified, 0 unverified, 0 unquoted"
}

@test "a finding with no quote is counted unquoted" {
  report $'- [x] [90] src/app.js:3 — wrong'
  run verify
  assert_failure 1
  assert_line "quotes: 0 verified, 0 unverified, 1 unquoted"
}

@test "a short path resolves by unique suffix against the changed files" {
  report $'- [ ] [90] app.js:4 — changed\n  > line 4 changed'
  run verify
  assert_success
}

@test "a quote 4 lines away from the cited line is unverified" {
  report $'- [ ] [90] src/app.js:8 — wrong\n  > line 4 changed'
  run verify
  assert_failure 1
  report $'- [ ] [90] src/app.js:7 — wrong\n  > line 4 changed'
  run verify
  assert_success
}

@test "a changed file missing from Coverage is listed" {
  report $'- [ ] [90] src/app.js:3 — wrong\n  > const total' "read: src/app.js"
  run verify
  assert_failure 1
  assert_line "coverage: 2 changed files, 1 not in ### Coverage: src/old.js"
}

@test "untracked files count as changed; docs/reviews/ does not" {
  echo new >src/new.js
  report $'- [ ] [90] src/app.js:3 — wrong\n  > const total'
  run verify
  assert_failure 1
  assert_line "coverage: 3 changed files, 1 not in ### Coverage: src/new.js"
}

@test "a missing ### Checks makes the report incomplete" {
  report $'- [ ] [90] src/app.js:3 — wrong\n  > const total'
  sed -i.bak '/^### Checks$/d' "$REPORT" && rm -f "$REPORT.bak"
  run verify
  assert_failure 1
  assert_line "status: incomplete (missing: ### Checks)"
}

@test "a codex report without ### Run is complete" {
  report $'- [ ] [90] src/app.js:3 — wrong\n  > const total' "read: src/app.js, src/old.js" codex
  run verify
  assert_success
  assert_line "status: complete"
}

@test "antigravity and cross reports without ### Run are complete, whatever the file is called" {
  for kind in antigravity cross; do
    report $'- [ ] [90] src/app.js:3 — wrong\n  > const total' "read: src/app.js, src/old.js" "$kind"
    run verify
    assert_success
    assert_line "status: complete"
  done
  report $'- [ ] [90] src/app.js:3 — wrong\n  > const total' "read: src/app.js, src/old.js" cross
  mv "$REPORT" docs/reviews/2026-01-01-000000-abc-antigravity.md
  sed -i.bak 's/^## Cross review:/## Review:/' docs/reviews/2026-01-01-000000-abc-antigravity.md
  run scripts/verify-review.sh docs/reviews/2026-01-01-000000-abc-antigravity.md
  assert_success
}

@test "no base branch: coverage is not checked" {
  report $'- [ ] [90] src/app.js:3 — wrong\n  > const total'
  run env BASE_BRANCH=nosuchbranch scripts/verify-review.sh "$REPORT"
  assert_line "coverage: not checked (no base)"
}

@test "a finding in a nonexistent file is unverified: file not found" {
  report $'- [ ] [90] src/ghost.js:1 — wrong\n  > anything at all'
  run verify
  assert_failure 1
  assert_line "- unverified [90] src/ghost.js:1 — file not found"
}

@test "usage: no argument or a missing file exits 2" {
  run scripts/verify-review.sh
  assert_failure 2
  run scripts/verify-review.sh docs/reviews/none.md
  assert_failure 2
}

@test "a bold label before the path is parsed; a finding with no parsable path is unparsed and an issue (B1)" {
  report $'- [ ] [90] **Blocking (Data)** `src/app.js:3` — wrong\n  > const total = items.reduce((a, b) => a + b, 0);\n- [ ] [85] **Warning** the whole file is odd\n  > anything at all'
  run verify
  assert_failure 1
  assert_line "quotes: 1 verified, 0 unverified, 0 unquoted, 1 unparsed"
  assert_line --partial "- unparsed: - [ ] [85] **Warning** the whole file is odd"
}

@test "a one-token quote under 12 characters is unverified: quote too short (B2)" {
  report $'- [ ] [90] src/app.js:3 — wrong\n  > );'
  run verify
  assert_failure 1
  assert_line "- unverified [90] src/app.js:3 — quote too short"
}

@test "coverage matches exact paths on the read: line only (B3)" {
  mkdir -p lib && echo x >lib/src-app.js
  report $'- [ ] [90] src/app.js:3 — wrong\n  > const total = items.reduce((a, b) => a + b, 0);' $'read: `lib/src/app.js`, x/src/old.js\nnot read (reason): src/app.js, src/old.js (skipped)'
  run verify
  assert_failure 1
  assert_line --partial "3 not in ### Coverage: lib/src-app.js, src/app.js, src/old.js"
}

@test "a quote of a removed line verifies only with the (removed) prefix (Opus 55)" {
  report $'- [ ] [90] src/app.js:4 — wrong\n  > (removed) line four'
  run verify
  assert_success
  report $'- [ ] [90] src/old.js:1 — wrong\n  > old helper'
  run verify
  assert_failure 1
  assert_line "- unverified [90] src/old.js:1 — quote not found within ±3 lines"
}

@test "a path outside the repository is never opened (A10)" {
  echo "secret line here" >"$BATS_TEST_TMPDIR/outside.txt"
  report "- [ ] [90] $BATS_TEST_TMPDIR/outside.txt:1 — wrong"$'\n  > secret line here'
  run verify
  assert_failure 1
  assert_line --partial "path outside the repository"
  report $'- [ ] [90] ../outside.txt:1 — wrong\n  > secret line here'
  run verify
  assert_line --partial "path outside the repository"
}

@test "a changed symlink to a file outside the repo, cited by its short name, is not verified and the outside file is never opened (item A)" {
  printf '%s\n' "outside secret line" >"$BATS_TEST_TMPDIR/outside.txt"
  ln -s "$BATS_TEST_TMPDIR/outside.txt" src/escape
  git add -A && git commit -qm link
  report $'- [ ] [90] escape:1 — wrong\n  > outside secret line' 'read: src/app.js, src/old.js, src/escape'
  run verify
  assert_failure 1
  assert_line "quotes: 0 verified, 1 unverified, 0 unquoted"
  assert_line --partial "file not found"
}

@test "the remote-tracking base wins over a stale local base: coverage uses origin/main's changed set (item A)" {
  # origin/main is at the first feature commit (src/old.js already gone); local main still sits at the original base
  git update-ref refs/remotes/origin/main HEAD
  echo "later" >src/other.js
  git add -A && git commit -qm later
  report $'- [ ] [90] `src/app.js:3` — wrong\n  > const total = items.reduce((a, b) => a + b, 0);' 'read: src/app.js, src/other.js'
  run verify
  assert_success
  assert_line "coverage: 2 changed files, 0 not in ### Coverage"
  assert_line --regexp 'base: origin/main@'
}

@test "a NUL byte in a cited path is unverified and printed as ?, not a crash" {
  report $'- [ ] [90] src/app.jsNULBYTE:3 — wrong\n  > const total = items.reduce((a, b) => a + b, 0);'
  perl -pi -e 's/NULBYTE/\0/' "$REPORT"
  run verify
  assert_failure 1
  assert_line "### Verification"
  assert_line "quotes: 0 verified, 1 unverified, 0 unquoted"
  assert_line "- unverified [90] src/app.js?:3 — path outside the repository"
  refute_output --partial "Traceback"
}
