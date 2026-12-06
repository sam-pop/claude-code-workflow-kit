#!/usr/bin/env bats
# template/.claude/optional/cross-review-antigravity.sh through the seat (scripts/cross-review.sh) with the
# antigravity extra on and codex off: the exact agy call, what each failure of `agy usage` and of the main run
# turns into, and the prompt on stdin. agy and gitleaks are stubs (tests/stubs/). The numbered
# guarantees are the list in docs/rollout.md (Extras, Cross-review seat).

# shellcheck disable=SC2153,SC2016  # KIT and TARGET come from helpers.bash; $-strings are literal commands under test
load helpers
bats_require_minimum_version 1.5.0

setup() {
  isolate
  installed_target
  cd "$TARGET" || exit 1
  bash scripts/extras.sh on antigravity >/dev/null
  printf '.env\n' >.gitignore
  mkdir -p src
  printf 'one\ntwo\n' >src/app.txt
  git add -A
  git commit -qm "app"
  git update-ref refs/remotes/origin/main HEAD
  use_stub agy gitleaks
  echo change >>src/app.txt
}

seat() { scripts/cross-review.sh "$@" 2>"$BATS_TEST_TMPDIR/seat.err"; } # $output is stdout only; stderr is in seat.err
agy_calls() { find "$STUB_LOG" -name 'agy.*.argv0' | wc -l | tr -d ' '; }
codex_calls() { find "$STUB_LOG" -name 'codex.*.argv' | wc -l | tr -d ' '; }
# The arguments of agy call $1, one per line.
agy_args() {
  python3 -I -c 'import sys
for a in open(sys.argv[1], "rb").read().split(b"\0")[:-1]:
    print(a.decode())' "$STUB_LOG/agy.$1.argv0"
}

@test "exact agy call: the prompt on stdin as one stream-json message, an empty -p=, plan mode, sandbox, an explicit deny rule for every tool action and no allow or ask rule; no argument holds prompt text (guarantees 2, 9)" {
  run seat high
  assert_success
  run agy_args 1
  assert_output "usage"
  run agy_args 2
  assert_line --index 0 "--input-format"
  assert_line --index 1 "stream-json"
  assert_line --index 2 "--output-format"
  assert_line --index 3 "stream-json"
  assert_line --index 4 "--print-timeout"
  assert_line --index 5 --regexp '^(48[0-9]|49[0-5])s$'
  assert_line --index 6 "--mode"
  assert_line --index 7 "plan"
  assert_line --index 8 "--sandbox"
  assert_line --index 9 "--effort"
  assert_line --index 10 "high"
  assert_line --index 11 "--settings"
  assert_line --index 12 '{"artifactReviewPolicy":"always-proceed","permissions":{"deny":["command(*)","read_file(*)","write_file(*)","mcp(*)","read_url(*)"]}}'
  assert_line --index 13 "-p="
  assert_equal "${#lines[@]}" 14
  refute_output --partial '"allow"'
  refute_output --partial '"ask"'
  # the prompt is on stdin and in no argument: neither the opening line nor a line of the diff is in argv
  run grep -c -a -e 'independent second-opinion reviewer' -e '+change' -e 'BEGIN DIFF' "$STUB_LOG/agy.2.argv0"
  assert_output 0
  grep -q 'independent second-opinion reviewer' "$STUB_LOG/agy.2.stdin"
}

@test "agy starts in an empty directory outside the repository, and gets the scanned prompt, byte for byte, as the content of one stream-json message on stdin (guarantee 2)" {
  run seat high
  assert_success
  for n in 1 2; do
    [[ "$(cat "$STUB_LOG/agy.$n.cwd")" != "$(pwd -P)" ]]
    assert_equal "$(cat "$STUB_LOG/agy.$n.ls")" "."
  done
  [[ ! -s "$STUB_LOG/agy.1.stdin" ]]
  assert_equal "$(wc -l <"$STUB_LOG/agy.2.stdin" | tr -d ' ')" 1
  # what agy decoded from stdin is the file gitleaks scanned
  cmp "$STUB_LOG/agy.2.prompt" "$STUB_LOG/gitleaks.scanned"
  head -c 60 "$STUB_LOG/agy.2.prompt" | grep -q "You are an independent second-opinion reviewer"
  grep -q '^+change$' "$STUB_LOG/agy.2.prompt"
  [[ "$(tail -n 1 "$STUB_LOG/agy.2.prompt")" == "=== END DIFF ===" ]]
  assert_equal "$(grep -c '^argv:' "$STUB_LOG/gitleaks.log")" 1
}

@test "a response is relayed under the Antigravity header with its verdict" {
  run seat high
  assert_success
  assert_line --index 0 --regexp '^## Antigravity review: high origin/main\.\.worktree — agy-default/high — commit [0-9a-f]{4,}$'
  assert_line --index 1 "seat: fallback · order codex,antigravity · codex: off · antigravity: reported"
  assert_line "stub agy report"
  [[ "${lines[${#lines[@]} - 1]}" == "VERDICT: MERGE" ]]
}

@test "a run whose tools were all denied and whose response is empty is no response, not a review (guarantee 9)" {
  STUB_AGY=denied run seat high
  assert_failure 6
  assert_output --partial "- antigravity: unavailable, prompt handed over (no response (3 tool calls denied: Run command, Read file, Write file))"
}

@test "sign-in failure in the main run: not signed in, prompt handed over" {
  STUB_AGY=auth run seat high
  assert_failure 6
  assert_output --partial 'unavailable, prompt handed over (not signed in (run `agy` once))'
}

@test "sign-in failure in agy usage: not signed in and the main run is never started, so the prompt is not handed over" {
  STUB_AGY_USAGE=auth run seat high
  assert_failure 6
  assert_output --partial '- antigravity: unavailable (not signed in (run `agy` once))'
  assert_equal "$(agy_calls)" 1
}

@test "a Five Hour limit at 0% in agy usage: not sent, the reset is in the owed record" {
  STUB_AGY_USAGE=five0 run seat high
  assert_failure 6
  assert_output --partial "- antigravity: unavailable (quota: Five Hour Limit Remaining 0%, resets 2026-12-06T18:12:03Z)"
  assert_output --partial "earliest known reset: 2026-12-06T18:12:03Z"
  assert_equal "$(agy_calls)" 1
}

@test "a Weekly limit at 0% in agy usage: not sent, the reset is in the owed record" {
  STUB_AGY_USAGE=weekly0 run seat high
  assert_failure 6
  assert_output --partial "- antigravity: unavailable (quota: Weekly Limit Remaining 0%, resets 2026-12-13T01:12:03Z)"
  assert_output --partial "earliest known reset: 2026-12-13T01:12:03Z"
  assert_equal "$(agy_calls)" 1
}

@test "agy usage that is unreadable or hangs does not block the run: it goes ahead and the seat line says usage unknown" {
  STUB_AGY_USAGE=garbage run seat high
  assert_success
  assert_line --index 1 --partial "antigravity: reported (usage unknown)"
  rm -f "$STUB_LOG"/agy.*
  STUB_AGY_USAGE=sleep CROSS_REVIEW_BUDGET=30 run seat high
  assert_success
  assert_line --index 1 --partial "antigravity: reported (usage unknown)"
  sleep 1
  run ! kill -0 "$(cat "$STUB_LOG/agy.usage.child.pid")" 2>/dev/null
}

@test "print timeout with no turn and no token: startup hung, and the message names agy mcp list" {
  STUB_AGY=hung run seat high
  assert_failure 6
  assert_output --partial "startup hung: an MCP server that never connects? (agy mcp list; agy mcp remove <server> or finish its sign-in"
}

@test "print timeout after work was done: timed out, and the partial response is discarded, not relayed" {
  STUB_AGY=slow run seat high
  assert_failure 6
  assert_output --regexp 'timed out after [0-9]+ s \(partial response discarded\)'
  refute_output --partial "PARTIAL-MARKER"
}

@test "AGY_ERROR RESOURCE_EXHAUSTED is a quota failure, and the reset comes from the usage check" {
  STUB_AGY=quota run seat high
  assert_failure 6
  assert_output --partial "- antigravity: unavailable, prompt handed over (quota or rate limit)"
  assert_output --partial "earliest known reset: 2026-12-06T18:12:03Z"
}

@test "agy exit 2 means the invocation was rejected, a changed CLI" {
  STUB_AGY=usage-error run seat high
  assert_failure 6
  assert_output --partial "agy rejected the invocation (exit 2: a changed CLI?)"
}

@test "stdout that is not a JSON object is unreadable output, with the exit code" {
  STUB_AGY=garbage run seat high
  assert_failure 6
  assert_output --partial "unreadable output (exit 0)"
}

@test "a result event is found after step_update events, and a stream with no result event is unreadable output" {
  STUB_AGY=noresult run seat high
  assert_failure 6
  assert_output --partial "- antigravity: unavailable, prompt handed over (unreadable output (exit 0))"
}

@test "a big prompt is not capped by the OS argument limit: 300 KB goes to agy on stdin and the review is reported" {
  python3 -I -c 'import sys; sys.stdout.write(("x" * 99 + "\n") * 3000)' >src/big.txt
  run seat high
  assert_success
  assert_line --index 0 --regexp '^## Antigravity review: '
  [[ $(wc -c <"$STUB_LOG/agy.2.prompt") -gt 290000 ]]
  cmp "$STUB_LOG/agy.2.prompt" "$STUB_LOG/gitleaks.scanned"
}

# The seat decodes what it reads with errors="replace", so a Latin-1 byte in a changed file reaches every provider
# as U+FFFD (valid UTF-8); a prompt that is not valid UTF-8 can only come to an adapter from outside the seat.
@test "a Latin-1 byte in an untracked text file reaches the prompt as U+FFFD, so the seat still hands Antigravity valid UTF-8" {
  printf 'caf\351\n' >src/latin1.txt
  run seat high
  assert_success
  python3 -I -c 'import sys; t = open(sys.argv[1], "rb").read().decode("utf-8"); sys.exit(0 if "caf\ufffd" in t else 1)' "$STUB_LOG/agy.2.prompt"
}

@test "an adapter given a prompt that is not valid UTF-8 reports unavailable, not handed over, and never calls agy" {
  printf 'review this: caf\351\n' >"$BATS_TEST_TMPDIR/bad.md"
  mkdir -p "$BATS_TEST_TMPDIR/out" "$BATS_TEST_TMPDIR/empty"
  run bash -c '
    put() { printf "%s=%s\n" "$2" "$3" >>"$1/result"; }
    res() { sed -n "s/^$2=//p" "$1/result" | tail -n 1; }
    scaled() { echo "$1"; }
    . scripts/cross-review-antigravity.sh
    adapter_run "$1" "$2" "$3" 500
    echo "status=$(res "$3" status) handed=$(res "$3" handed) reason=$(res "$3" reason)"' _ \
    "$BATS_TEST_TMPDIR/bad.md" "$BATS_TEST_TMPDIR/empty" "$BATS_TEST_TMPDIR/out"
  assert_success
  assert_output "status=unavailable handed=no reason=prompt is not valid UTF-8"
  assert_equal "$(agy_calls)" 0
}

@test "with codex on as well, fallback runs codex first and does not call agy when codex reports" {
  use_stub codex
  bash scripts/extras.sh on codex >/dev/null
  git add -A && git commit -qm "codex on" && git update-ref refs/remotes/origin/main HEAD
  echo change >>src/app.txt
  run seat high
  assert_success
  assert_line --index 0 --regexp '^## Codex review: '
  assert_equal "$(codex_calls)" 1
  assert_equal "$(agy_calls)" 0
}

@test "a hung agy that ignores its print timeout is killed with its child at the limit, and the seat is owed (the kill at the limit)" {
  start=$SECONDS
  STUB_AGY=sleep CROSS_REVIEW_BUDGET=12 run seat high
  assert_failure 6
  assert_output --regexp 'no answer within [0-9]+ s \(startup hung\?\)'
  ((SECONDS - start < 17))
  sleep 1
  run ! kill -0 "$(cat "$STUB_LOG/agy.child.pid")" 2>/dev/null
  run ! kill -0 "$(cat "$STUB_LOG/agy.2.pid")" 2>/dev/null
}

# Run the seat in the background, wait for the file $1 (the stub is hanging), send TERM and leave the exit status in
# $term_rc. A seat that does not die at once is killed by a watchdog after 8 s, which shows as exit 137.
term_seat_when() {
  scripts/cross-review.sh high >"$BATS_TEST_TMPDIR/bg.out" 2>&1 3>&- &
  seat_pid=$!
  for _ in $(seq 1 100); do
    [[ -e "$1" ]] && break
    sleep 0.2
  done
  [[ -e "$1" ]] || return 1
  (sleep 8 && kill -KILL "$seat_pid" 2>/dev/null) 3>&- &
  watchdog=$!
  kill -TERM "$seat_pid"
  term_rc=0
  wait "$seat_pid" || term_rc=$?
  kill "$watchdog" 2>/dev/null || true
}

# After the seat is gone, nothing of it may still be writing: an adapter that outlived the seat reports its own
# errors ("No such file or directory", the temporary directory being removed) into the seat's stderr.
only_seat_lines() {
  run grep -vc '^cross-review: antigravity: ' "$BATS_TEST_TMPDIR/bg.out"
  assert_output 0
}

@test "seat TERM while the agy usage preflight hangs: the preflight, its child and the adapter are gone, agy is never started on the prompt and the seat exits 143" {
  export STUB_AGY_USAGE=sleep
  term_seat_when "$STUB_LOG/agy.usage.child.pid"
  [[ $term_rc -eq 143 ]] || fail "the seat exited $term_rc, not 143"
  sleep 3
  only_seat_lines
  assert_equal "$(agy_calls)" 1 # the usage call only
  run bash -c 'ls "$1"/agy.*.prompt 2>/dev/null | wc -l | tr -d " "' _ "$STUB_LOG"
  assert_output 0
  for f in "$STUB_LOG/agy.1.pid" "$STUB_LOG/agy.usage.child.pid"; do
    run ! kill -0 "$(cat "$f")" 2>/dev/null
  done
}

@test "seat TERM while the agy usage preflight hangs, on a host without pgrep: the adapter still goes with the seat" {
  mkdir -p "$BATS_TEST_TMPDIR/nopgrep"
  printf '#!/bin/sh\nexit 127\n' >"$BATS_TEST_TMPDIR/nopgrep/pgrep"
  chmod +x "$BATS_TEST_TMPDIR/nopgrep/pgrep"
  export PATH="$BATS_TEST_TMPDIR/nopgrep:$PATH"
  STUB_AGY_USAGE="sleep" term_seat_when "$STUB_LOG/agy.usage.child.pid"
  [[ $term_rc -eq 143 ]] || fail "the seat exited $term_rc, not 143"
  sleep 3
  only_seat_lines
  run bash -c 'ls "$1"/agy.*.prompt 2>/dev/null | wc -l | tr -d " "' _ "$STUB_LOG"
  assert_output 0
  for f in "$STUB_LOG/agy.1.pid" "$STUB_LOG/agy.usage.child.pid"; do
    run ! kill -0 "$(cat "$f")" 2>/dev/null
  done
}

@test "seat TERM during a hung main agy run leaves neither agy nor its child alive, and the seat exits 143" {
  export STUB_AGY=sleep
  term_seat_when "$STUB_LOG/agy.child.pid"
  [[ $term_rc -eq 143 ]] || fail "the seat exited $term_rc, not 143"
  sleep 3
  only_seat_lines
  for f in "$STUB_LOG/agy.2.pid" "$STUB_LOG/agy.child.pid"; do
    run ! kill -0 "$(cat "$f")" 2>/dev/null
  done
}

@test "a plan review sends only the plan text and is headed as a plan review" {
  printf '# Blueprint\nStep 1: add a cache.\n' >plan.md
  run seat plan plan.md
  assert_success
  assert_line --index 0 "## Antigravity plan review: plan.md — agy-default/high"
  grep -q "Step 1: add a cache." "$STUB_LOG/agy.2.prompt"
  grep -q "=== BEGIN PLAN ===" "$STUB_LOG/agy.2.prompt"
  run grep -c 'diff --git' "$STUB_LOG/agy.2.prompt"
  assert_output 0
}
