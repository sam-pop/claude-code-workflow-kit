#!/usr/bin/env bats
# The review loop (#40, part A): `scripts/cross-review.sh delta <from> <to>` (a re-check of the fix commits only),
# delta reports saved with a round number, the usage-limit check that reads only a CLI's own error line, the
# newest Neon model for agy, and the headless Claude seat (read-only tools) behind Codex and Antigravity.
# Codex, agy, claude, gh and gitleaks are stubs; no model is called.

# shellcheck disable=SC2153,SC2016,SC2030,SC2031  # KIT and TARGET come from helpers.bash; $-strings are literal
load helpers
bats_require_minimum_version 1.5.0

setup() {
  isolate
  installed_target
  cd "$TARGET" || exit 1
  bash scripts/extras.sh on codex >/dev/null
  mkdir -p src
  printf 'one\ntwo\n' >src/app.txt
  git add -A
  git commit -qm "app"
  publish
  use_stub codex agy gitleaks claude
  unset CROSS_REVIEW_CLAUDE_MODEL STUB_CODEX_DELTA_TEXT STUB_AGY_MODELS
  # A gh that knows one pull request: `gh pr view --json number,body,comments` prints it; anything else fails.
  cat >"$BATS_TEST_TMPDIR/stubs/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB_LOG/gh.args"
[[ -n "${STUB_GH_DOWN:-}" ]] && { echo "gh: not logged in" >&2; exit 1; }
if [[ "$1 $2" == "pr view" ]]; then
  printf '{"number":7,"body":"PR-BODY-MARKER\\n## Review record\\nF1 open","comments":[{"author":{"login":"rev"},"body":"PR-COMMENT-MARKER"}]}\n'
  exit 0
fi
exit 1
SH
  chmod +x "$BATS_TEST_TMPDIR/stubs/gh"
}

publish() { git update-ref refs/remotes/origin/main HEAD; }
seat() { scripts/cross-review.sh "$@" 2>"$BATS_TEST_TMPDIR/seat.err"; }
guard_cmd() { python3 -I -c 'import json,sys; print(json.dumps({"tool_input": {"command": sys.argv[1]}}))' "$1" | scripts/cross-review.sh guard; }
codex_calls() { find "$STUB_LOG" -name 'codex.*.argv' | wc -l | tr -d ' '; }
claude_calls() { cat "$STUB_LOG/claude.count" 2>/dev/null || echo 0; }
# Turn extras on in a commit the base holds, so the tooling check sees no change.
on_and_publish() {
  local x
  for x in "$@"; do bash scripts/extras.sh on "$x" >/dev/null; done
  git add -A && git commit -qm "extras on" && publish
}
# A branch with a feature commit, a committed review report and a fix commit; FROM is the reviewed commit.
mk_delta() {
  git checkout -q -b feat
  printf 'FEATURE-LINE\n' >src/feature.txt
  git add -A && git commit -qm "feature"
  printf '## Codex review: high — commit abc1234\nF1 [Important] src/feature.txt:1 — PRIOR-FINDING-MARKER\nVERDICT: NEEDS FIXES\n' \
    >docs/reviews/2026-12-20-120000-abc1234-codex.md
  git add -A && git commit -qm "review report"
  FROM=$(git rev-parse --short HEAD)
  printf 'FIX-LINE\n' >src/fix.txt
  git add -A && git commit -qm "fix F1: FIX-MSG-MARKER"
}

# --- delta mode ---

@test "guard allows delta <from> <to> and denies a delta without both refs or with anything after them" {
  for c in "scripts/cross-review.sh delta abc1234 HEAD" 'bash "$CLAUDE_PROJECT_DIR/scripts/cross-review.sh" delta origin/main feat'; do
    run guard_cmd "$c"
    assert_success
  done
  for c in "scripts/cross-review.sh delta abc1234" "scripts/cross-review.sh delta" "scripts/cross-review.sh delta a b c" \
    "scripts/cross-review.sh delta a b; id" 'scripts/cross-review.sh delta a $(id)'; do
    run guard_cmd "$c"
    assert_failure 2
  done
}

@test "delta: a missing or bad ref exits 2 and nothing is sent" {
  mk_delta
  for args in "delta" "delta $FROM" "delta $FROM nosuchref" "delta -x HEAD"; do
    # shellcheck disable=SC2086  # the words are the arguments
    run scripts/cross-review.sh $args
    assert_failure 2
  done
  assert_equal "$(codex_calls)" 0
}

@test "delta: the prompt holds only the fix commits, their messages, the PR body and comments, the prior report, the rubric and the output contract" {
  mk_delta
  run seat delta "$FROM" HEAD
  assert_success
  p=$(cat "$STUB_LOG/codex.1.prompt")
  for want in "+FIX-LINE" "FIX-MSG-MARKER" "PR-BODY-MARKER" "PR-COMMENT-MARKER" "PRIOR-FINDING-MARKER" "Severity rubric" \
    'Critical = ' 'Important = ' 'Minor = ' 'Nit = ' 'first line exactly `delta: fixed` or `delta: not fixed`' \
    'fixed|partly|not fixed|parked' 'NEW [Critical|Important|Minor|Nit] file:line' 'Not checked:'; do
    [[ "$p" == *"$want"* ]] || fail "prompt lacks: $want"
  done
  [[ "$p" != *"FEATURE-LINE"* ]] || fail "the reviewed feature commit leaked into the delta"
  grep -q 'pr view --json number,body,comments' "$STUB_LOG/gh.args"
}

@test "delta: output contract: a delta header with both shas, the seat line, the report's delta line first, no VERDICT line" {
  mk_delta
  to=$(git rev-parse --short HEAD)
  STUB_CODEX_DELTA_TEXT=$'delta: not fixed\nF1 — partly — no test\nNEW [Important] src/fix.txt:1 — breaks x — fix y\nNot checked: none' run seat delta "$FROM" HEAD
  assert_success
  assert_line --index 0 --regexp "^## Codex delta review: $FROM\.\.$to — gpt-6\.1-sol/high — commit $to\$"
  assert_line --index 1 --regexp '^seat: fallback · order codex,antigravity,claude · codex: reported'
  assert_line --index 2 "delta: not fixed" # bats drops the empty line after the seat line
  assert_line "NEW [Important] src/fix.txt:1 — breaks x — fix y"
  refute_output --partial "VERDICT:"
}

@test "delta: gh unavailable still reviews, and the prompt says the PR body and comments are missing" {
  mk_delta
  STUB_GH_DOWN=1 run seat delta "$FROM" HEAD
  assert_success
  grep -q 'PR body and comments: not available' "$STUB_LOG/codex.1.prompt"
}

@test "delta: a report without a delta line is not a review: the next seat runs; with none left the run is owed (exit 6)" {
  mk_delta
  STUB_CODEX_DELTA_TEXT='I have created the implementation plan' run seat delta "$FROM" HEAD
  assert_failure 6
  assert_line --index 0 --regexp "^## Cross review owed: delta $FROM\.\.[0-9a-f]+ — commit [0-9a-f]+\$"
  assert_output --partial "codex: unavailable, prompt handed over (no delta line)"
  assert_output --partial "retry: run the cross-reviewer again (scripts/cross-review.sh delta $FROM "
  on_and_publish antigravity
  git checkout -q feat 2>/dev/null || true
  STUB_CODEX_DELTA_TEXT='I have created the implementation plan' run seat delta "$FROM" HEAD
  assert_success
  assert_line --index 0 --regexp '^## Antigravity delta review: '
  assert_output --partial "delta: fixed"
}

@test "delta: a report committed after the reviewed commit still reaches the prompt" {
  git checkout -q -b feat
  printf 'FEATURE-LINE\n' >src/feature.txt
  git add -A && git commit -qm "feature"
  from=$(git rev-parse --short HEAD)
  printf '## Codex review: high — commit %s\nF1 [Important] src/feature.txt:1 — LATE-REPORT-MARKER\n' "$from" \
    >docs/reviews/2026-12-20-120000-"$from"-codex.md
  git add -A && git commit -qm "review report"
  printf 'FIX-LINE\n' >src/fix.txt
  git add -A && git commit -qm "fix F1"
  STUB_GH_DOWN=1 run seat delta "$from" HEAD
  assert_success
  grep -q '^=== docs/reviews/2026-12-20-120000-.*-codex.md ===$' "$STUB_LOG/codex.1.prompt" # in the reports section, not only the diff
}

@test "delta: no earlier report and no pull request means nothing to re-check: exit 2, nothing sent" {
  git checkout -q -b feat
  printf 'FEATURE-LINE\n' >src/feature.txt
  git add -A && git commit -qm "feature"
  from=$(git rev-parse --short HEAD)
  printf 'FIX-LINE\n' >src/fix.txt
  git add -A && git commit -qm "fix"
  STUB_GH_DOWN=1 run seat delta "$from" HEAD
  assert_failure 2
  assert_equal "$(codex_calls)" 0
}

# gh_pr <body> [<comment>]: the stub gh answers with a pull request that holds these texts.
gh_pr() {
  python3 -I -c 'import json,sys
print(json.dumps({"number":7,"body":sys.argv[1],"comments":[{"author":{"login":"rev"},"body":c} for c in sys.argv[2:]]}))' "$@" >"$BATS_TEST_TMPDIR/pr.json"
  printf '#!/usr/bin/env bash\ncat "%s"\n' "$BATS_TEST_TMPDIR/pr.json" >"$BATS_TEST_TMPDIR/stubs/gh"
}
# A feature commit and a fix commit, with no report; FROM is the reviewed commit.
mk_bare_delta() {
  git checkout -q -b feat
  printf 'FEATURE-LINE\n' >src/feature.txt
  git add -A && git commit -qm "feature"
  FROM=$(git rev-parse --short HEAD)
  printf 'FIX-LINE\n' >src/fix.txt
  git add -A && git commit -qm "fix"
}

@test "delta: a pull request that records no findings is no source: exit 2, nothing sent" {
  mk_bare_delta
  tpl=$(cat "$KIT/template/.claude/optional/roadmap/templates/pull_request_template.md")
  for body in "" "Adds a feature" $'## Review record\n\n## Notes\nx' $'## Review record\n- Review owed' \
    $'## Review record\n- Codex · head abc1234 · NEEDS FIXES · Critical 0, Important 3' "$tpl" "${tpl//$'\n'/$'\r\n'}"; do
    gh_pr "$body" "looks nice"
    run seat delta "$FROM" HEAD
    assert_failure 2
    grep -q 'no earlier findings' "$BATS_TEST_TMPDIR/seat.err"
  done
  assert_equal "$(codex_calls)" 0
}

@test "delta: a filled Review record, or a review report in a comment, is a source" {
  mk_bare_delta
  gh_pr $'Adds a feature\r\n\r\n## Review record\r\n\r\n- F1 [Important] src/feature.txt:1 open'
  run seat delta "$FROM" HEAD
  assert_success
  gh_pr "Adds a feature" $'## Codex review: high a..b — commit abc1234\n\n### Standards\n- F1 open'
  run seat delta "$FROM" HEAD
  assert_success
}

@test "delta: an owed record or the reviews README on the branch is no source: exit 2, nothing sent" {
  mk_bare_delta
  printf '## Cross review owed: high a..b — commit abc1234\n- codex: unavailable\n' >docs/reviews/2026-12-20-120000-abc1234-owed.md
  echo "more" >>docs/reviews/README.md
  git add -A && git commit -qm "records"
  STUB_GH_DOWN=1 run seat delta "$FROM" HEAD
  assert_failure 2
  assert_equal "$(codex_calls)" 0
}

@test "a TMPDIR inside the repository is refused: a provider's empty directory must not sit under the change" {
  mkdir -p .tmp
  printf 'x\n' >>src/app.txt
  TMPDIR="$PWD/.tmp" run seat high origin/main
  assert_failure 2
  assert_equal "$(codex_calls)" 0
  grep -q 'TMPDIR' "$BATS_TEST_TMPDIR/seat.err"
}

@test "delta reports are saved with a round number per commit, and an earlier round is never overwritten" {
  sha=$(git rev-parse --short HEAD)
  for first in "## Codex delta review: a..b — gpt-6.1-sol/high — commit $sha" "## Claude delta review: a..b — m/default — commit $sha" \
    "## Cross delta review: a..b — both — commit $sha"; do
    python3 -I -c 'import json,sys; print(json.dumps({"last_assistant_message": sys.argv[1]}))' "$first"$'\ndelta: fixed' \
      | scripts/capture-review.sh stop
  done
  run bash -c "ls docs/reviews | grep -- '-delta-r' | sed 's/.*-$sha-//' | sort"
  assert_output $'delta-r1.md\ndelta-r2.md\ndelta-r3.md'
  [[ "$(head -1 docs/reviews/*-"$sha"-delta-r1.md)" == "## Codex delta review:"* ]]
}

# --- usage limits ---

@test "codex: review text that mentions usage limits is not a usage limit; only the CLI's own ERROR line is" {
  echo change >>src/app.txt
  STUB_CODEX_RC=1 STUB_CODEX_ERR=$'codex\nThe review notes usage limits in the copy.' run seat high
  assert_failure 6
  assert_output --partial "codex: unavailable, prompt handed over (failed (exit 1: The review notes usage limits in the copy.))"
  refute_output --partial "quota"
  STUB_CODEX_RC=1 STUB_CODEX_ERR="ERROR: You've hit your usage limit. Try again at 2:43 PM." run seat high
  assert_failure 6
  assert_output --partial "codex: unavailable, prompt handed over (quota or rate limit; codex says: ERROR: You've hit your usage limit."
}

@test "claude: a review that mentions a usage limit is a review; the CLI's own limit line is not" {
  on_and_publish claude
  echo change >>src/app.txt
  STUB_CODEX_RC=1 STUB_CODEX_ERR="ERROR: You've hit your usage limit." \
    STUB_CLAUDE_OUTPUT=$'### Summary\nClaude AI usage limit reached is quoted in the docs\nVERDICT: MERGE' run seat high
  assert_success
  assert_line --index 0 --regexp '^## Claude review: '
  rm -f "$STUB_LOG"/claude*
  STUB_CODEX_RC=1 STUB_CODEX_ERR="ERROR: You've hit your usage limit." STUB_CLAUDE_EXIT=1 \
    STUB_CLAUDE_OUTPUT='Claude AI usage limit reached|1766300000' run seat high
  assert_failure 6
  assert_output --partial "claude: unavailable, prompt handed over (quota or usage limit)"
}

# --- agy model ---

@test "agy runs the newest gemini-N-neon-high that agy models lists (numeric, not lexical), and says so in the header" {
  bash scripts/extras.sh off codex >/dev/null
  on_and_publish antigravity
  echo change >>src/app.txt
  STUB_AGY_MODELS=$'gemini-3-neon-high\tGemini 3 Neon\ngemini-10-neon-high\tGemini 10 Neon\ngemini-4.5-neon-high\ngemini-11-neon-low\ngemini-12-neon-high-preview\nclaude-x' run seat high
  assert_success
  assert_line --index 0 --regexp '^## Antigravity review: high origin/main\.\.worktree — gemini-10-neon-high/high — commit [0-9a-f]+$'
  main=$(grep -l main "$STUB_LOG"/agy.*.kind | head -1)
  tr '\0' '\n' <"${main%.kind}.argv0" | grep -qx -- --model
  tr '\0' '\n' <"${main%.kind}.argv0" | grep -qx gemini-10-neon-high
}

@test "agy models failing or listing no Neon falls back to the pinned gemini-4-neon-high, and the seat line says so" {
  bash scripts/extras.sh off codex >/dev/null
  on_and_publish antigravity
  echo change >>src/app.txt
  for m in fail $'gemini-3-flash\nother'; do
    rm -f "$STUB_LOG"/agy.*
    STUB_AGY_MODELS="$m" run seat high
    assert_success
    assert_line --index 0 --regexp ' — gemini-4-neon-high/high — '
    assert_output --partial "antigravity: reported (model fallback: no Neon in agy models)"
  done
}

# --- the headless Claude seat ---

@test "claude seat: read-only tools only, the prompt on stdin, run from an empty directory (no project settings or hooks load), the opus alias by default" {
  on_and_publish claude
  echo change >>src/app.txt
  STUB_CODEX_RC=1 STUB_CODEX_ERR="ERROR: You've hit your usage limit." STUB_CLAUDE_OUTPUT=$'### Summary\nok\nVERDICT: MERGE' run seat high
  assert_success
  assert_line --index 0 --regexp '^## Claude review: high origin/main\.\.worktree — opus/default — commit [0-9a-f]+$'
  assert_equal "$(claude_calls)" 1
  run python3 -I -c 'import sys; print("\n".join(a.decode() for a in open(sys.argv[1], "rb").read().split(b"\0")[:-1]))' "$STUB_LOG/claude-1.args"
  assert_output "-p
--model
opus
--tools
Read,Grep,Glob
--allowedTools
Read
Grep
Glob
--permission-mode
dontAsk
--strict-mcp-config
--no-session-persistence
--verbose
--output-format
json"
  grep -q '^=== BEGIN DIFF ===$' "$STUB_LOG/claude-1.stdin"
  read -r cwd entries <"$STUB_LOG/claude-1.cwd"
  [[ "$cwd" != "$(pwd -P)"* && "$entries" == entries=0 ]] || fail "claude ran in $cwd ($entries)"
}

@test "claude seat: CROSS_REVIEW_CLAUDE_MODEL picks the model; a bad value exits 2 with nothing sent" {
  on_and_publish claude
  echo change >>src/app.txt
  CROSS_REVIEW_CLAUDE_MODEL=claude-fable-5-2 CROSS_REVIEW_ORDER=claude STUB_CLAUDE_OUTPUT=$'ok\nVERDICT: MERGE' run seat high
  assert_success
  assert_line --index 0 --regexp ' — claude-fable-5-2/default — '
  for v in "x; id" "--dangerously-skip-permissions" ""; do
    CROSS_REVIEW_CLAUDE_MODEL="$v" CROSS_REVIEW_ORDER=claude run scripts/cross-review.sh high
    assert_failure 2
    assert_output --partial "CROSS_REVIEW_CLAUDE_MODEL"
  done
  assert_equal "$(claude_calls)" 1
}

# claude_json <served model> <text>: what `claude -p --verbose --output-format json` prints (checked against the real CLI).
claude_json() {
  python3 -I -c 'import json,sys
print(json.dumps([{"type":"system","subtype":"init","model":"claude-init-9"},
  {"type":"assistant","message":{"model":sys.argv[1],"content":[{"type":"text","text":sys.argv[2]}]}},
  {"type":"result","result":sys.argv[2]}]))' "$1" "$2"
}

@test "claude seat: the header names the model that served the review, and the report is the review text, not the JSON" {
  on_and_publish claude
  echo change >>src/app.txt
  CROSS_REVIEW_ORDER=claude STUB_CLAUDE_OUTPUT=$(claude_json claude-opus-5-6 $'### Summary\nsérved ok\nVERDICT: MERGE') run seat high
  assert_success
  assert_line --index 0 --regexp ' — claude-opus-5-6/default — commit [0-9a-f]+$'
  assert_line "sérved ok"
  assert_line "VERDICT: MERGE"
  refute_output --partial '"type"'
}

@test "claude seat: with no served model in the JSON the header falls back to the alias" {
  on_and_publish claude
  echo change >>src/app.txt
  for out in '{"type":"result","result":"ok\nVERDICT: MERGE"}' "$(claude_json '<synthetic>' $'ok\nVERDICT: MERGE')"; do
    CROSS_REVIEW_ORDER=claude STUB_CLAUDE_OUTPUT="$out" run seat high
    assert_success
    assert_line --index 0 --regexp ' — opus/default — '
    assert_line "VERDICT: MERGE"
    refute_output --partial '"type"'
  done
}

@test "claude seat: a usage limit inside the JSON is a usage limit; JSON with no result text is no review" {
  on_and_publish claude
  echo change >>src/app.txt
  CROSS_REVIEW_ORDER=claude STUB_CLAUDE_EXIT=1 STUB_CLAUDE_OUTPUT=$(claude_json '<synthetic>' "You've hit your limit · resets 3pm") run seat high
  assert_failure 6
  assert_output --partial "claude: unavailable, prompt handed over (quota or usage limit)"
  CROSS_REVIEW_ORDER=claude STUB_CLAUDE_OUTPUT='[{"type":"result","subtype":"error_max_turns"}]' run seat high
  assert_failure 6
  assert_output --partial "claude: unavailable, prompt handed over (no response)"
}

@test "diff is one review: CROSS_REVIEW_MODE=both starts one provider, and the next only when it cannot review" {
  on_and_publish antigravity
  echo change >>src/app.txt
  CROSS_REVIEW_MODE=both run seat diff
  assert_success
  assert_line --index 0 --regexp '^## Codex review: diff '
  assert_equal "$(codex_calls)" 1
  assert_equal "$(find "$STUB_LOG" -name 'agy.*.argv0' | wc -l | tr -d ' ')" 0
  STUB_CODEX_RC=1 STUB_CODEX_ERR="boom" CROSS_REVIEW_MODE=both run seat diff
  assert_success
  assert_line --index 0 --regexp '^## Antigravity review: diff '
}

@test "claude seat: JSON with no result row, or an error result, is no review" {
  on_and_publish claude
  echo change >>src/app.txt
  for out in '[{"type":"assistant","message":{"model":"claude-opus-5-6","content":[{"type":"text","text":"VERDICT: MERGE"}]}}]' \
    '{"type":"error","error":"VERDICT: MERGE"}' '[]' 'null' \
    '[{"type":"result","is_error":true,"result":"API Error: 500\nVERDICT: MERGE"}]'; do
    CROSS_REVIEW_ORDER=claude STUB_CLAUDE_OUTPUT="$out" run seat high
    assert_failure 6
    assert_output --partial "claude: unavailable, prompt handed over ("
    refute_line "VERDICT: MERGE"
  done
}

@test "owed only when all three seats fail; when the Claude seat reports the run is a review" {
  on_and_publish antigravity claude
  echo change >>src/app.txt
  export STUB_CODEX_RC=1 STUB_CODEX_ERR="ERROR: You've hit your usage limit." STUB_AGY_USAGE=five0
  STUB_CLAUDE_EXIT=1 STUB_CLAUDE_OUTPUT='Claude AI usage limit reached|1766300000' run seat high
  assert_failure 6
  assert_line --index 0 --regexp '^## Cross review owed: '
  assert_line --regexp '^- codex: unavailable'
  assert_line --regexp '^- antigravity: unavailable \(quota'
  assert_line --regexp '^- claude: unavailable'
  rm -f "$STUB_LOG"/claude*
  STUB_CLAUDE_OUTPUT=$'### Summary\nok\nVERDICT: MERGE' run seat high
  assert_success
  assert_line --index 0 --regexp '^## Claude review: '
  assert_line --index 1 --regexp 'codex: unavailable.* · antigravity: unavailable \(quota.* · claude: reported$'
  refute_output --partial "owed"
}

@test "extras.sh knows claude: on moves the adapter, status lists it" {
  run bash scripts/extras.sh on claude
  assert_success
  [[ -f scripts/cross-review-claude.sh && ! -e .claude/optional/cross-review-claude.sh ]]
  run bash scripts/extras.sh status
  assert_line "claude: on"
}

@test "a Claude seat report is saved as -claude.md (plan: -claude-plan.md)" {
  for pair in "## Claude review: high a..b — m/default — commit abc1234|claude" "## Claude plan review: p.md — m/default|claude-plan"; do
    python3 -I -c 'import json,sys; print(json.dumps({"last_assistant_message": sys.argv[1]}))' "${pair%%|*}"$'\nbody' \
      | scripts/capture-review.sh stop
    run bash -c 'ls docs/reviews'
    assert_output --regexp -- "-${pair##*|}\.md"
  done
}

@test "metrics: Claude seat and delta reports are not counted as reviewer-agent reviews; a delta report closes a delta-owed record" {
  bash scripts/extras.sh on metrics >/dev/null
  d=docs/reviews
  printf '## Review: x\n- [x] [1] a\n' >"$d/2026-12-20-100000-abc1234-review.md"
  printf '## Claude review: high a..b — m/default — commit abc1234\nVERDICT: BLOCK\n' >"$d/2026-12-20-100001-abc1234-claude.md"
  printf '## Cross review owed: delta a1..abc1234 — commit abc1234\n' >"$d/2026-12-20-100002-abc1234-owed.md"
  printf '## Codex delta review: a1..abc1234 — g/high — commit abc1234\ndelta: fixed\n' >"$d/2026-12-20-100003-abc1234-delta-r1.md"
  run bash scripts/review-stats.sh
  assert_line --regexp '^reviews \(30d\): 1 '
  assert_line "claude (30d): reports 1 fixed 0 dismissed 0 verdicts 1 block 1 (100%)"
  assert_line "cross-review owed (30d): 1 open 0"
}
