#!/usr/bin/env bats
# merge-when-green.sh: merge a pull request only when every check on its exact head succeeded. Runs against a
# fake GitHub (tests/fixtures/fake_gh.py behind tests/stubs/gh); every call is logged to $STUB_LOG/gh.jsonl, so
# "never merged" is checked from GitHub's side: no MergePr call, and the pull request still OPEN.

# shellcheck disable=SC2153,SC2016,SC2030,SC2031  # KIT and TARGET are set by helpers.bash; literal $ in test text; a test exports its own fake-GitHub switch
load helpers
bats_require_minimum_version 1.5.0

MWG=scripts/roadmap/merge-when-green.sh
FIX="$BATS_TEST_DIRNAME/fixtures/roadmap"
HEAD=a1b2c3d4e5f60718293a4b5c6d7e8f9012345678
MOVED=ffffffffffffffffffffffffffffffffffffffff

setup() {
  isolate
  roadmap_target
  use_stub gh
  cp "$FIX/valid.yml" project.config.yml
  export STUB_GH_STATE="$BATS_TEST_TMPDIR/github.json"
  export ROADMAP_WAIT_SCALE=0
}

# A completed check run, a check run still going, and a commit status, as GitHub returns them.
cr() { printf '{"__typename":"CheckRun","name":"%s","status":"COMPLETED","conclusion":"%s"}' "$1" "$2"; }
crp() { printf '{"__typename":"CheckRun","name":"%s","status":"IN_PROGRESS","conclusion":null}' "$1"; }
sc() { printf '{"__typename":"StatusContext","context":"%s","state":"%s"}' "$1" "$2"; }

# The fake GitHub holds one open pull request, acme/widgets#12, at $HEAD. $1 is a JSON object merged over it.
mk_pr() {
  python3 -I -c '
import json, sys
pr = {"number": 12, "id": "PR_12", "state": "OPEN", "headRefOid": sys.argv[2], "contexts": []}
pr.update(json.loads(sys.argv[3]))
json.dump({"pulls": {"acme/widgets": [pr]}}, open(sys.argv[1], "w"))' "$STUB_GH_STATE" "$HEAD" "$1"
  : >"$STUB_LOG/gh.jsonl"
}

# Print a Python expression over the fake GitHub's pull request (pr).
pr() {
  python3 -I -c 'import json, sys; pr = json.load(open(sys.argv[1]))["pulls"]["acme/widgets"][0]; print(eval(sys.argv[2]))' "$STUB_GH_STATE" "$1"
}

calls() { grep -c -F -- "$1" "$STUB_LOG/gh.jsonl" || true; }
merges() { calls '"op":"MergePr"'; }
polls() { calls '"op":"PrChecks"'; }

@test "merge-when-green: a head prefix shorter than 12 hex characters is a usage error" {
  run "$MWG" 12 a1b2c3d --apply
  assert_failure 2
  [ ! -s "$STUB_LOG/gh.jsonl" ] # no gh call at all
}

@test "merge: a StatusContext SUCCESS and a CheckRun SUCCESS together are green, and the merge names the polled head" {
  mk_pr '{"contexts":['"$(sc legacy-ci SUCCESS),$(cr build SUCCESS)"']}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply
  assert_success
  assert_output --partial "MERGED #12 at a1b2c3d4"
  assert_equal "$(pr 'pr["state"]')" MERGED
  assert_equal "$(merges)" 1
  assert_equal "$(polls)" 2 # green on one poll is not enough: the same checks must be green on the next too
  grep -q "\"expectedHeadOid\":\"$HEAD\"" "$STUB_LOG/gh.jsonl"
}

@test "merge: SKIPPED and NEUTRAL check runs count as passing" {
  mk_pr '{"contexts":['"$(cr lint SKIPPED),$(cr docs NEUTRAL),$(cr test SUCCESS)"']}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply
  assert_success
  assert_equal "$(pr 'pr["state"]')" MERGED
}

@test "merge: with no checks at all it never merges, and polls until the timeout (zero checks is not green)" {
  mk_pr '{"contexts":[]}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply --timeout-min 3
  assert_failure 1
  assert_output --partial "no checks reported"
  assert_output --partial "timed out after 3 minutes; not merged"
  assert_equal "$(merges)" 0
  assert_equal "$(polls)" 3
  assert_equal "$(pr 'pr["state"]')" OPEN
}

@test "merge: every failing conclusion or state stops it at once without merging" {
  local bad
  for bad in "cr FAILURE" "cr CANCELLED" "cr TIMED_OUT" "cr ACTION_REQUIRED" "cr STARTUP_FAILURE" "cr STALE" "sc FAILURE" "sc ERROR"; do
    # the failing check sits behind a passing one and a running one: failure wins over pending
    mk_pr '{"contexts":['"$(cr ok SUCCESS),$(crp slow),$(${bad%% *} broken "${bad#* }")"']}'
    run "$MWG" 12 a1b2c3d4e5f6 --apply
    assert_failure 1
    assert_output --partial "CI failed; not merging"
    assert_output --partial "broken: ${bad#* }"
    assert_equal "$(merges)" 0
    assert_equal "$(polls)" 1
  done
}

@test "merge: a pending check is waited for, and it merges on the poll where everything has finished" {
  mk_pr '{"contexts":['"$(crp build),$(sc legacy PENDING)"'],"before_polls":[{},{"contexts":['"$(cr build SUCCESS),$(sc legacy SUCCESS)"']}]}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply
  assert_success
  assert_output --partial "pending"
  assert_equal "$(polls)" 3
  assert_equal "$(merges)" 1
}

@test "merge: a check that never finishes times out with exit 1 and no merge" {
  mk_pr '{"contexts":['"$(crp build)"']}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply --timeout-min 2
  assert_failure 1
  assert_output --partial "timed out after 2 minutes; not merged"
  assert_equal "$(merges)" 0
  assert_equal "$(polls)" 2
}

@test "merge: a head that does not start with the expected prefix exits 1 without merging" {
  mk_pr '{"contexts":['"$(cr build SUCCESS)"']}'
  run "$MWG" 12 deadbeef0000 --apply
  assert_failure 1
  assert_output --partial "head moved to a1b2c3d4"
  assert_equal "$(merges)" 0
}

@test "merge: a pull request that is no longer open exits 0 with nothing to do" {
  local state
  for state in CLOSED MERGED; do
    mk_pr '{"state":"'$state'","contexts":['"$(cr build FAILURE)"']}'
    run "$MWG" 12 a1b2c3d4e5f6 --apply
    assert_success
    assert_output --partial "PR #12 is $state; nothing to do"
    assert_equal "$(merges)" 0
  done
}

@test "merge: without --apply it checks once, says what it would do, and never calls mergePullRequest" {
  mk_pr '{"contexts":['"$(cr build SUCCESS)"']}'
  run "$MWG" 12 a1b2c3d4e5f6
  assert_success
  assert_output --partial "would merge #12 at a1b2c3d4"
  assert_output --partial "after one more green poll"
  assert_output --partial "--apply"
  assert_equal "$(merges)" 0
  assert_equal "$(calls '"mutating":true')" 0
  assert_equal "$(polls)" 1
  assert_equal "$(pr 'pr["state"]')" OPEN
}

@test "merge: a dry run on a failed check exits 1, and on a pending check exits 0 and says it would wait" {
  mk_pr '{"contexts":['"$(cr build FAILURE)"']}'
  run "$MWG" 12 a1b2c3d4e5f6
  assert_failure 1
  assert_output --partial "CI failed; would not merge"
  mk_pr '{"contexts":['"$(crp build)"']}'
  run "$MWG" 12 a1b2c3d4e5f6
  assert_success
  assert_output --partial "would wait"
  assert_equal "$(polls)" 1
  assert_equal "$(merges)" 0
}

@test "merge: the head moving between the last poll and the merge is refused by GitHub, so exit 1 and nothing merges" {
  mk_pr '{"contexts":['"$(cr build SUCCESS)"'],"after_polls":[{},{"headRefOid":"'$MOVED'"}]}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply
  assert_failure 1
  assert_output --partial "head moved to ffffffff"
  # the merge asked for the head that was polled, not the new one
  assert_equal "$(merges)" 1
  grep -q "\"expectedHeadOid\":\"$HEAD\"" "$STUB_LOG/gh.jsonl"
  assert_equal "$(pr 'pr["state"]')" OPEN
}

@test "merge: another session merging it between the last poll and the merge is exit 0, not a failure" {
  mk_pr '{"contexts":['"$(cr build SUCCESS)"'],"after_polls":[{},{"state":"MERGED"}]}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply
  assert_success
  assert_output --partial "PR #12 is MERGED; nothing to do"
}

@test "merge: a merge answer lost after GitHub merged is confirmed by re-reading, with exactly one merge call" {
  mk_pr '{"contexts":['"$(cr build SUCCESS)"']}'
  export STUB_GH_FAIL="MergePr:1:502:applied"
  run "$MWG" 12 a1b2c3d4e5f6 --apply
  assert_success
  assert_equal "$(merges)" 1
  assert_equal "$(pr 'pr["state"]')" MERGED
}

@test "merge: --method squash and rebase reach GitHub as SQUASH and REBASE, and the default is MERGE" {
  mk_pr '{"contexts":['"$(cr build SUCCESS)"']}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply
  assert_success
  assert_equal "$(pr 'pr["merged_with"]')" MERGE
  mk_pr '{"contexts":['"$(cr build SUCCESS)"']}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply --method squash
  assert_success
  assert_equal "$(pr 'pr["merged_with"]')" SQUASH
  mk_pr '{"contexts":['"$(cr build SUCCESS)"']}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply --method rebase
  assert_success
  assert_equal "$(pr 'pr["merged_with"]')" REBASE
}

@test "merge: a failing check on the second page of checks is seen (only the first page read would merge)" {
  mk_pr '{"contexts":['"$(cr a SUCCESS),$(cr b SUCCESS),$(cr c SUCCESS),$(cr d SUCCESS),$(cr e FAILURE)"']}'
  STUB_GH_PAGE=2 run "$MWG" 12 a1b2c3d4e5f6 --apply
  assert_failure 1
  assert_output --partial "CI failed; not merging"
  assert_equal "$(merges)" 0
}

@test "merge: a pull request that does not exist exits 1" {
  mk_pr '{}'
  run "$MWG" 99 a1b2c3d4e5f6 --apply
  assert_failure 1
  assert_output --partial "pull request #99 not found"
}

@test "merge: bad arguments exit 2 and call nothing" {
  mk_pr '{}'
  run "$MWG"
  assert_failure 2
  assert_output --partial "Usage:"
  run "$MWG" abc a1b2c3d4e5f6
  assert_failure 2
  run "$MWG" 12 not-hex
  assert_failure 2
  run "$MWG" 12 a1b2c3d4e5f6 --method fast-forward
  assert_failure 2
  run "$MWG" 12 a1b2c3d4e5f6 --timeout-min 0
  assert_failure 2
  run "$MWG" 12 a1b2c3d4e5f6 --bogus
  assert_failure 2
  assert_equal "$(polls)" 0
}

@test "merge: a missing project.config.yml exits 2 and names it" {
  rm project.config.yml
  run "$MWG" 12 a1b2c3d4e5f6
  assert_failure 2
  assert_output --partial "project.config.yml"
}

@test "merge: without gh on PATH it exits 1 and says so" {
  path_without gh
  run "$MWG" 12 a1b2c3d4e5f6
  assert_failure 1
  assert_output --partial "gh is required"
}

@test "merge: a second check that appears on the second poll is waited for, and nothing merges until the same checks are green twice in a row (F6)" {
  # poll 1: build green. poll 2: e2e has been registered and is running. poll 3: both green. poll 4: both green again.
  mk_pr '{"contexts":['"$(cr build SUCCESS)"'],"before_polls":[{},{"contexts":['"$(cr build SUCCESS),$(crp e2e)"']},{"contexts":['"$(cr build SUCCESS),$(cr e2e SUCCESS)"']}]}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply
  assert_success
  assert_equal "$(polls)" 4
  assert_equal "$(merges)" 1
}

@test "merge: a new check that is already green on the second poll still restarts the count, so the same set must hold on two polls (F6)" {
  mk_pr '{"contexts":['"$(cr build SUCCESS)"'],"before_polls":[{},{"contexts":['"$(cr build SUCCESS),$(cr lint SUCCESS)"']}]}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply
  assert_success
  assert_equal "$(polls)" 3
  assert_equal "$(merges)" 1
}

@test "merge: all checks passing but the rollup not yet SUCCESS is not green, and times out without merging (F6)" {
  mk_pr '{"rollup_state":"PENDING","contexts":['"$(cr build SUCCESS)"']}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply --timeout-min 3
  assert_failure 1
  assert_output --partial "timed out after 3 minutes; not merged"
  assert_equal "$(merges)" 0
}

@test "merge: the confirming poll may come after the last waiting poll, so --timeout-min 1 can still merge (F6)" {
  mk_pr '{"contexts":['"$(cr build SUCCESS)"']}'
  run "$MWG" 12 a1b2c3d4e5f6 --apply --timeout-min 1
  assert_success
  assert_equal "$(merges)" 1
}

@test "merge: a pull request closed without merging after a lost merge answer says so and never claims MERGED (F14)" {
  mk_pr '{"contexts":['"$(cr build SUCCESS)"'],"after_polls":[{},{"state":"CLOSED"}]}'
  export STUB_GH_FAIL="MergePr:1:502"
  run "$MWG" 12 a1b2c3d4e5f6 --apply
  assert_success
  assert_output --partial "closed without merging"
  refute_output --partial "MERGED"
  assert_equal "$(pr 'pr["state"]')" CLOSED
}

@test "merge: run from the dormant .claude/optional/roadmap directory it refuses with exit 2 and names extras.sh (F12)" {
  bash scripts/extras.sh off roadmap >/dev/null
  run .claude/optional/roadmap/merge-when-green.sh 12 a1b2c3d4e5f6
  assert_failure 2
  assert_output --partial "scripts/extras.sh on roadmap"
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" = 1 ]
}
