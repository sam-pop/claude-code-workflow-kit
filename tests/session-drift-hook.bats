#!/usr/bin/env bats
# session-drift-hook.sh: the UserPromptSubmit hook. One line of context when the branch's issue is CLOSED or the
# session transcript is old; silent otherwise, always exit 0. Real git; GitHub is the fake behind tests/stubs/gh.

# shellcheck disable=SC2153,SC2016,SC2031  # KIT and TARGET are set by helpers.bash; literal $ in test text
load helpers
bats_require_minimum_version 1.5.0

HOOK=scripts/session-drift-hook.sh

setup() {
  isolate
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  mkdir -p "$TMPDIR"
  export STUB_GH_STATE="$BATS_TEST_TMPDIR/github.json"
  export SESSION_DRIFT_GIT_TIMEOUT_S=2 SESSION_DRIFT_GH_TIMEOUT_S=2
}

# The fake GitHub: issue $1 of acme/widgets in state $2 (open or closed).
issue() {
  printf '{"current_repo":"acme/widgets","repos":{"acme/widgets":{"id":"R_1"}},"issues":{"acme/widgets":[{"number":%s,"state":"%s"}]}}\n' "$1" "$2" >"$STUB_GH_STATE"
}
gh_calls() { { grep -c '"op":"issueView"' "$STUB_LOG/gh.jsonl" 2>/dev/null || true; } | head -1; }
# Run the hook the way Claude Code does: the project in CLAUDE_PROJECT_DIR, the hook JSON on stdin.
hook() {
  CLAUDE_PROJECT_DIR="$PWD" run --separate-stderr "$HOOK" <<<"${1-"{}"}"
}
on_branch() {
  git checkout -q -b "$1"
}

@test "drift hook: roadmap off prints nothing and exits 0, even for a closed issue" {
  installed_target
  cd "$TARGET" || exit 1
  use_stub gh
  issue 12 closed
  on_branch feat/12-x
  hook
  assert_success
  assert_output ""
  [[ ! -s "$STUB_LOG/gh.jsonl" ]]
}

@test "drift hook: a CLOSED issue in the branch name gives exactly one line starting with the finish flag" {
  roadmap_target
  use_stub gh
  issue 12 closed
  on_branch feat/12-x
  hook
  assert_success
  assert_equal "$(wc -l <<<"$output" | tr -d ' ')" 1
  [[ "$output" == "🏁 #12"* ]] || fail "unexpected: $output"
  assert_equal "$stderr" ""
}

@test "drift hook: an OPEN issue is silent" {
  roadmap_target
  use_stub gh
  issue 12 open
  on_branch feat/12-x
  hook
  assert_success
  assert_output ""
}

@test "drift hook: a branch with no issue number, or a detached HEAD, is silent and never calls gh" {
  roadmap_target
  use_stub gh
  issue 12 closed
  hook
  assert_output ""
  git checkout -q --detach
  hook
  assert_output ""
  [[ ! -s "$STUB_LOG/gh.jsonl" ]]
}

@test "drift hook: a failing gh is silent, exit 0, and the answer is cached for 10 minutes (a second call runs no gh)" {
  roadmap_target
  use_stub gh
  issue 12 closed
  on_branch feat/12-x
  STUB_GH_FAIL="issueView:1+:502" hook
  assert_success
  assert_output ""
  assert_equal "$(gh_calls)" 1
  hook
  assert_success
  assert_output ""
  assert_equal "$(gh_calls)" 1
}

@test "drift hook: a gh that hangs is cut off at the timeout, silent, exit 0, well inside 10 s" {
  roadmap_target
  use_stub gh
  issue 12 closed
  on_branch feat/12-x
  start=$SECONDS
  SESSION_DRIFT_GH_TIMEOUT_S=0.5 STUB_GH_FAIL="issueView:1+:timeout" STUB_GH_HANG=30 hook
  assert_success
  assert_output ""
  ((SECONDS - start < 10))
}

@test "drift hook: a closed answer is cached too, so a second call prints the line without running gh" {
  roadmap_target
  use_stub gh
  issue 12 closed
  on_branch feat/12-x
  hook
  hook
  [[ "$output" == "🏁 #12"* ]]
  assert_equal "$(gh_calls)" 1
}

@test "drift hook: two repos with the same issue number do not share a cache entry" {
  roadmap_target one
  use_stub gh
  issue 12 closed
  on_branch feat/12-x
  hook
  [[ "$output" == "🏁 #12"* ]]
  one=$TARGET
  cd "$BATS_TEST_TMPDIR" || exit 1
  roadmap_target two
  issue 12 open
  on_branch feat/12-x
  hook
  assert_output ""
  assert_equal "$(gh_calls)" 2
  [[ "$one" != "$TARGET" ]]
}

@test "drift hook: an old session transcript gives one hourglass line (needs a file birth time: macOS)" {
  roadmap_target
  use_stub gh
  : >"$BATS_TEST_TMPDIR/transcript.jsonl"
  python3 -I -c 'import os, sys; os.stat(sys.argv[1]).st_birthtime' "$BATS_TEST_TMPDIR/transcript.jsonl" 2>/dev/null \
    || skip "this platform has no file birth time"
  sleep 1
  SESSION_MAX_HOURS=0 hook "{\"transcript_path\":\"$BATS_TEST_TMPDIR/transcript.jsonl\"}"
  assert_success
  assert_equal "$(wc -l <<<"$output" | tr -d ' ')" 1
  [[ "$output" == "⏱"* ]] || fail "unexpected: $output"
  SESSION_MAX_HOURS=12 hook "{\"transcript_path\":\"$BATS_TEST_TMPDIR/transcript.jsonl\"}"
  assert_output ""
}

@test "drift hook: stdin that is not JSON exits 0 and prints nothing, even on a closed issue's branch" {
  roadmap_target
  use_stub gh
  issue 12 closed
  on_branch feat/12-x
  hook "this is not json"
  assert_success
  assert_output ""
  assert_equal "$stderr" ""
}

@test "drift hook: a symlink planted at the cache path is neither read nor written through" {
  roadmap_target
  use_stub gh
  issue 12 open
  on_branch feat/12-x
  key=$(python3 -I -c 'import hashlib, os, sys; print(hashlib.sha256(os.path.realpath(sys.argv[1]).encode()).hexdigest()[:12])' "$PWD")
  echo CLOSED >"$BATS_TEST_TMPDIR/victim"
  ln -s "$BATS_TEST_TMPDIR/victim" "$TMPDIR/kit-issue-state-$key-12"
  hook
  assert_success
  assert_output ""                                        # the planted CLOSED was not trusted
  assert_equal "$(cat "$BATS_TEST_TMPDIR/victim")" CLOSED # and nothing was written through the link
}
