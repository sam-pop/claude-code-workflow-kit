#!/usr/bin/env bats
# release-prod-checks.sh: list the `Prod check:` line of every pull request a release ships, failing closed.
# Real git in a scratch repo; GitHub is the fake behind tests/stubs/gh (commit -> pull requests, pull request
# title and body), so no test touches the network.

# shellcheck disable=SC2153,SC2016  # KIT and TARGET are set by helpers.bash; literal $ in test text
load helpers
bats_require_minimum_version 1.5.0

RPC=scripts/roadmap/release-prod-checks.sh
FIX="$BATS_TEST_DIRNAME/fixtures/roadmap"

setup() {
  isolate
  roadmap_target
  use_stub gh
  cp "$FIX/valid.yml" project.config.yml
  export STUB_GH_STATE="$BATS_TEST_TMPDIR/github.json"
  printf '{"current_repo":"acme/widgets","repos":{"acme/widgets":{"id":"R_1"}}}\n' >"$STUB_GH_STATE"
  BASE_SHA=$(git rev-parse HEAD)
}

# A commit on the current branch; prints its sha.
commit() {
  echo "$1" >>"f.txt"
  git add f.txt
  git commit -qm "$1"
  git rev-parse HEAD
}

# pr <number> <title> <body> <sha>... : a merged pull request into main that these commits came from.
# pr_to <base-ref> ... is the same for another base branch.
pr() { pr_to main "$@"; }
pr_to() {
  python3 -I -c '
import json, sys
path, ref, n, title, body = sys.argv[1:6]
s = json.load(open(path))
s.setdefault("pulls", {}).setdefault("acme/widgets", [])
if not any(p["number"] == int(n) for p in s["pulls"]["acme/widgets"]):
    s["pulls"]["acme/widgets"].append({"number": int(n), "title": title, "body": body})
for sha in sys.argv[6:]:
    s.setdefault("commit_pulls", {}).setdefault(sha, []).append(
        {"number": int(n), "merged_at": "2026-12-01T00:00:00Z", "base": {"ref": ref}})
json.dump(s, open(path, "w"))' "$STUB_GH_STATE" "$@"
}

@test "release-prod-checks: no arguments exits 2 with the usage line" {
  run "$RPC"
  assert_failure 2
  assert_output --partial "usage:"
}

@test "release-prod-checks: a squash-merged pull request with a valid line passes and is printed with its title" {
  c1=$(commit one)
  pr 7 "Add the thing" $'Prod check: open /health and see 200\n\nCloses #3' "$c1"
  run "$RPC" "$BASE_SHA"
  assert_success
  assert_line "#7 Add the thing"
  assert_line "   Prod check: open /health and see 200"
}

@test "release-prod-checks: one pull request reached by two first-parent commits is listed once" {
  c1=$(commit one)
  c2=$(commit two)
  pr 7 "Two commits" "Prod check: none — internal refactor" "$c1" "$c2"
  run "$RPC" "$BASE_SHA"
  assert_success
  assert_equal "$(grep -c '^#7 ' <<<"$output")" 1
  assert_line "   Prod check: none — internal refactor"
}

@test "release-prod-checks: a commit with no merged pull request into the base branch is UNMAPPED" {
  c1=$(commit one)
  commit two >/dev/null
  pr 7 "Mapped" "Prod check: none — docs only" "$c1"
  run "$RPC" "$BASE_SHA"
  assert_failure 1
  assert_output --partial "UNMAPPED"
  assert_output --partial "two"
}

@test "release-prod-checks: a pull request merged into another branch than base_branch is UNMAPPED" {
  sed -i.bak 's/^base_branch: main$/base_branch: trunk/' project.config.yml
  rm project.config.yml.bak
  c1=$(commit one)
  pr 7 "Into main" "Prod check: none — docs only" "$c1"
  run "$RPC" "$BASE_SHA"
  assert_failure 1
  assert_output --partial "UNMAPPED"
  # the same pull request into trunk maps
  pr_to trunk 8 "Into trunk" "Prod check: none — docs only" "$c1"
  run "$RPC" "$BASE_SHA"
  assert_success
  assert_output --partial "#8 Into trunk"
}

@test "release-prod-checks: BASE_BRANCH overrides the config" {
  c1=$(commit one)
  pr_to trunk 7 "Into trunk" "Prod check: none — docs only" "$c1"
  BASE_BRANCH=trunk run "$RPC" "$BASE_SHA"
  assert_success
}

@test "release-prod-checks: a failing gh api call is FAIL, exit 1" {
  c1=$(commit one)
  pr 7 "x" "Prod check: none — docs only" "$c1"
  STUB_GH_FAIL="commitPulls:1+:502" run "$RPC" "$BASE_SHA"
  assert_failure 1
  assert_output --partial "FAIL"
}

@test "release-prod-checks: a failing gh pr view is FAIL, exit 1" {
  c1=$(commit one)
  pr 7 "x" "Prod check: none — docs only" "$c1"
  STUB_GH_FAIL="prView:1+:502" run "$RPC" "$BASE_SHA"
  assert_failure 1
  assert_output --partial "FAIL"
}

@test "release-prod-checks: a missing, repeated, late, empty, bare-none or placeholder line is MISSING or INVALID, exit 1" {
  c1=$(commit one)
  i=10
  while IFS='|' read -r want body; do
    i=$((i + 1))
    body=${body//\\n/$'\n'}
    pr "$i" "case $i" "$body" "$c1"
    python3 -I -c '
import json, sys
s = json.load(open(sys.argv[1])); s["commit_pulls"] = {sys.argv[2]: [{"number": int(sys.argv[3]), "merged_at": "x", "base": {"ref": "main"}}]}
json.dump(s, open(sys.argv[1], "w"))' "$STUB_GH_STATE" "$c1" "$i"
    run "$RPC" "$BASE_SHA"
    [[ "$status" -eq 1 ]] || fail "case $i ($body): exit $status"
    [[ "$output" == *"$want"* ]] || fail "case $i ($body): expected $want, got: $output"
  done <<'CASES'
MISSING|Closes #3
INVALID|Prod check: a\nProd check: b
INVALID|Intro line\nProd check: a
INVALID|\n\nSome text\nProd check: a
INVALID|Prod check:
INVALID|Prod check: none
INVALID|Prod check: none — 
INVALID|Prod check: <read-only steps, or none — why>
INVALID|Prod check: check <the page>
CASES
}

@test "release-prod-checks: an entry that is only invisible characters is INVALID, even before none" {
  c1=$(commit one)
  for body in $'Prod check: \xe2\x80\x8b' $'Prod check: \xe2\x80\x8bnone' $'Prod check: \xe2\x80\x8bnone — '; do
    python3 -I -c '
import json, sys
path, sha, body = sys.argv[1:4]
s = json.load(open(path))
s["pulls"] = {"acme/widgets": [{"number": 7, "title": "t", "body": body}]}
s["commit_pulls"] = {sha: [{"number": 7, "merged_at": "x", "base": {"ref": "main"}}]}
json.dump(s, open(path, "w"))' "$STUB_GH_STATE" "$c1" "$body"
    run "$RPC" "$BASE_SHA"
    [[ "$status" -eq 1 && "$output" == *INVALID* ]] || fail "$body: exit $status: $output"
  done
}

@test "release-prod-checks: a blank line or two before the line is fine; the line only counts when first" {
  c1=$(commit one)
  pr 7 "Leading blanks" $'\n\nProd check: look at the dashboard' "$c1"
  run "$RPC" "$BASE_SHA"
  assert_success
}

@test "release-prod-checks: control characters in a title or entry are printed as spaces, never raw" {
  c1=$(commit one)
  python3 -I -c '
import json, sys
path, sha = sys.argv[1:3]
s = json.load(open(path))
s["pulls"] = {"acme/widgets": [{"number": 7, "title": "T\x1b[31mred\u2028x\x9b", "body": "Prod check: look\x1b[2Jat it"}]}
s["commit_pulls"] = {sha: [{"number": 7, "merged_at": "x", "base": {"ref": "main"}}]}
json.dump(s, open(path, "w"))' "$STUB_GH_STATE" "$c1"
  run "$RPC" "$BASE_SHA"
  assert_success
  assert_line "#7 T [31mred x "
  assert_line "   Prod check: look [2Jat it"
  [[ "$output" != *$'\x1b'* ]]
}

@test "release-prod-checks: a base that is not on HEAD's first-parent chain is BAD RANGE, exit 1" {
  commit one >/dev/null
  git checkout -q -b side "$BASE_SHA"
  echo side >g.txt
  git add g.txt
  git commit -qm side
  other=$(git rev-parse HEAD)
  git checkout -q main
  git merge -q --no-ff side -m "merge side" # reachable from HEAD, but not on its first-parent chain
  run "$RPC" "$other"
  assert_failure 1
  assert_output --partial "BAD RANGE"
  run "$RPC" not-a-commit
  assert_failure 1
  assert_output --partial "BAD RANGE"
}

@test "release-prod-checks: the dormant copy under .claude/optional/roadmap exits 2 and names extras.sh" {
  mkdir -p "$BATS_TEST_TMPDIR/d/.claude/optional"
  cp -r scripts/roadmap "$BATS_TEST_TMPDIR/d/.claude/optional/roadmap"
  run "$BATS_TEST_TMPDIR/d/.claude/optional/roadmap/release-prod-checks.sh" x
  assert_failure 2
  assert_output --partial "extras.sh on roadmap"
}
