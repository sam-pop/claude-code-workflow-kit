#!/usr/bin/env bats
# roadmap.py bootstrap and the online check, run against a fake GitHub (tests/fixtures/fake_gh.py behind
# tests/stubs/gh). The fake's state is a JSON file the tests read back, and every call it gets is logged
# to $STUB_LOG/gh.jsonl, so "no write happened" and "no duplicate" are checked from GitHub's side.

# shellcheck disable=SC2153,SC2016  # KIT and TARGET are set by helpers.bash; literal $ in test text
load helpers
bats_require_minimum_version 1.5.0

RM=scripts/roadmap/roadmap.sh
FIX="$BATS_TEST_DIRNAME/fixtures/roadmap"

setup() {
  isolate
  roadmap_target
  use_stub gh
  cp "$FIX/valid.yml" project.config.yml
  export STUB_GH_STATE="$BATS_TEST_TMPDIR/github.json"
  export ROADMAP_WAIT_SCALE=0
  DATA="$BATS_TEST_TMPDIR/data" # valid.yml says ../data, resolved from the main checkout
  gh_world new-project
}

# Load a board fixture as the fake GitHub's state and start an empty call log.
gh_world() {
  cp "$FIX/board-$1.json" "$STUB_GH_STATE"
  : >"$STUB_LOG/gh.jsonl"
}

# Print a Python expression over the fake GitHub's state (s). The expressions are the constants and string
# literals in this file, never input from outside, so eval is safe here.
gh_state() {
  python3 -I -c 'import json, sys; s = json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$STUB_GH_STATE" "$1"
}

# Edit the fake GitHub's state: run Python statements over s (statements written in this file, as above).
gh_edit() {
  python3 -I -c 'import json, sys
p = sys.argv[1]
s = json.load(open(p))
exec(sys.argv[2])
json.dump(s, open(p, "w"), indent=1, sort_keys=True)' "$STUB_GH_STATE" "$1"
}

# How many logged gh calls contain the text "$1".
calls() { grep -c -F -- "$1" "$STUB_LOG/gh.jsonl" || true; }
writes() { calls '"mutating":true'; }

LABELS_UNIQUE='len({l["name"].lower() for l in s["labels"]["acme/widgets"]}) == len(s["labels"]["acme/widgets"])'
LABEL_COUNT='len(s["labels"]["acme/widgets"])'
PROJECTS='json.dumps(s["projects"], sort_keys=True)'
STATUS='json.dumps([f for f in s["projects"][0]["fields"] if f["name"] == "Status"][0], sort_keys=True)'

@test "dry run: no GitHub write, no local file, and the plan names every label, milestone, the board and its fields" {
  run "$RM" bootstrap
  assert_success
  assert_output --partial "would create  label      P0"
  assert_output --partial "would create  label      area:api"
  assert_output --partial "would create  milestone  M1 First release"
  assert_output --partial "would create  project    Widgets Roadmap"
  assert_output --partial "would create  link       acme/widgets"
  assert_output --partial "would create  field      Priority"
  assert_output --partial "would create  field      Effort"
  assert_output --partial "would create  field      Workstream"
  assert_output --partial "Nothing was written"
  run writes
  assert_output 0
  [[ ! -e "$DATA" ]] || fail "a dry run created the data directory"
}

@test "--apply on a new project creates labels, milestones, board, repo link and three fields, then exits 3 for the manual steps" {
  run "$RM" bootstrap --apply
  assert_failure 3
  run gh_state "$LABEL_COUNT"
  assert_output 13
  run gh_state "$LABELS_UNIQUE"
  assert_output True
  run gh_state '[m["title"] for m in s["milestones"]["acme/widgets"]]'
  assert_output "['M1 First release', 'M2 Growth']"
  run gh_state '[(p["title"], p["repos"]) for p in s["projects"]]'
  assert_output "[('Widgets Roadmap', ['R_widgets'])]"
  run gh_state '[(f["name"], f["dataType"], [o["name"] for o in f.get("options", [])]) for f in s["projects"][0]["fields"] if f["name"] in ("Priority", "Effort", "Workstream")]'
  assert_output "[('Priority', 'SINGLE_SELECT', ['P0', 'P1', 'P2', 'P3']), ('Effort', 'SINGLE_SELECT', ['S', 'M', 'L']), ('Workstream', 'TEXT', [])]"
  # every option carries a color and a description (the schema requires both)
  run gh_state 'all(o["color"] and o["description"] for f in s["projects"][0]["fields"] if f["name"] in ("Priority", "Effort") for o in f["options"])'
  assert_output True
}

@test "--apply never updates or deletes a field: the log has no such call and the Status JSON is byte-identical" {
  run "$RM" bootstrap --apply
  assert_failure 3
  run grep -c -E 'updateProjectV2Field|deleteProjectV2|UpdateField|DeleteField' "$STUB_LOG/gh.jsonl"
  assert_failure 1
  run gh_state "$STATUS == json.dumps(s['projects'][0]['status_at_creation'], sort_keys=True)"
  assert_output True
}

@test "--apply on a new project prints the Status steps, the workflow checklist with disabled workflows and the auto-add filter" {
  run "$RM" bootstrap --apply
  assert_failure 3
  assert_output --partial "Manual steps"
  assert_output --partial "[ ] Status: rename Todo to Triage"
  for opt in Next "In review" Blocked Parked; do assert_output --partial "[ ] Status: add the option $opt"; done
  # GitHub's own "In Progress" and "Done" already match, whatever the case
  refute_output --partial "add the option In progress"
  refute_output --partial "add the option Done"
  assert_output --partial "https://github.com/orgs/acme/projects/1/workflows"
  assert_output --partial '[ ] Workflow "Auto-add to project" is disabled: enable it'
  assert_output --partial "Auto-add filter must be is:issue is:open"
}

@test "a second --apply makes zero GitHub writes" {
  run "$RM" bootstrap --apply
  assert_failure 3
  : >"$STUB_LOG/gh.jsonl"
  run "$RM" bootstrap --apply
  assert_failure 3
  assert_output --partial "Applied: 0 created, 21 in place."
  run writes
  assert_output 0
}

@test "a board with its own Status and Priority: a missing option is reported, nothing on GitHub changes, exit 3" {
  gh_world cronxi-like
  run gh_state "$PROJECTS"
  before=$output
  run "$RM" bootstrap --apply
  assert_failure 3
  assert_output --partial "[ ] Priority: add the option P3"
  refute_output --partial "Status:"
  run writes
  assert_output 0
  run gh_state "$PROJECTS"
  assert_output "$before"
}

@test "an existing label that differs is reported and left alone" {
  gh_world cronxi-like
  run "$RM" bootstrap --apply
  assert_output --partial "differs       label      P0 (description differs; left as it is)"
  run gh_state '[l["description"] for l in s["labels"]["acme/widgets"] if l["name"] == "P0"]'
  assert_output "['existing']"
}

@test "an existing field of the wrong type is reported, never changed" {
  gh_world wrong-type
  run gh_state "$PROJECTS"
  before=$output
  run "$RM" bootstrap --apply
  assert_failure 3
  assert_output --partial "[ ] Priority is a TEXT field but must be SINGLE_SELECT"
  assert_output --partial "[ ] Workstream is a SINGLE_SELECT field but must be TEXT"
  run writes
  assert_output 0
  run gh_state "$PROJECTS"
  assert_output "$before"
}

@test "a disabled workflow shows in the checklist; an enabled one is only reminded" {
  gh_world cronxi-like
  gh_edit 's["projects"][0]["workflows"][4]["enabled"] = False'
  run "$RM" bootstrap
  assert_failure 3
  assert_output --partial '[ ] Workflow "Item closed" is disabled: enable it'
  refute_output --partial 'Workflow "Pull request merged" is disabled'
  assert_output --partial "Auto-add filter must be is:issue is:open"
}

@test "createLabel:3:502:applied (the write landed, the answer was lost) leaves one label, not two, and no blind retry" {
  STUB_GH_FAIL=createLabel:3:502:applied run "$RM" bootstrap --apply
  assert_failure 3
  run gh_state "$LABELS_UNIQUE"
  assert_output True
  run gh_state "$LABEL_COUNT"
  assert_output 13
  # a blind retry would be a 14th createLabel; the retry re-read the labels and found it
  run calls '"op":"createLabel"'
  assert_output 13
}

@test "a rate limit once, then success: the label is created after one retry" {
  STUB_GH_FAIL=createLabel:2:ratelimit run "$RM" bootstrap --apply
  assert_failure 3
  run gh_state "$LABEL_COUNT"
  assert_output 13
  run calls '"op":"createLabel"'
  assert_output 14
  run gh_state "$LABELS_UNIQUE"
  assert_output True
}

@test "a secondary rate limit on a milestone is retried the same way" {
  STUB_GH_FAIL=createMilestone:1:secondary run "$RM" bootstrap --apply
  assert_failure 3
  run gh_state 'len(s["milestones"]["acme/widgets"])'
  assert_output 2
}

@test "a 504 on a read is retried" {
  STUB_GH_FAIL=listLabels:1:504 run "$RM" bootstrap --apply
  assert_failure 3
  run gh_state "$LABEL_COUNT"
  assert_output 13
}

@test "retries exhausted: exit 1 after 5 attempts and the lock released; the rerun finishes with no duplicates" {
  STUB_GH_FAIL=createLabel:2-6:502 run "$RM" bootstrap --apply
  assert_failure 1
  assert_output --partial "gave up after 5 attempts"
  run gh_state "$LABEL_COUNT"
  assert_output 1
  [[ ! -e "$DATA/.lock" ]] || fail "the lock was left behind after a failed run"
  run "$RM" bootstrap --apply
  assert_failure 3
  run gh_state "$LABEL_COUNT"
  assert_output 13
  run gh_state "$LABELS_UNIQUE"
  assert_output True
}

@test "missing token scope: exit 1 with the gh auth refresh hint, one call, no retry, no write" {
  STUB_GH_FAIL='RepoInfo:1+:scopes' run "$RM" bootstrap --apply
  assert_failure 1
  assert_output --partial "gh auth refresh -s project"
  run calls '"op":"RepoInfo"'
  assert_output 1
  run writes
  assert_output 0
}

@test "a gh call that never answers is killed after ROADMAP_GH_TIMEOUT and the create is reconciled by a re-read" {
  local started=$SECONDS
  # the fake would hang for two minutes: the run only ends early if the child was killed at the timeout
  ROADMAP_GH_TIMEOUT=1 STUB_GH_HANG=120 STUB_GH_FAIL=createLabel:2:timeout:applied run "$RM" bootstrap --apply
  assert_failure 3
  ((SECONDS - started < 30)) || fail "the run did not end at the timeout: the hung gh was not killed"
  run gh_state "$LABELS_UNIQUE"
  assert_output True
  run gh_state "$LABEL_COUNT"
  assert_output 13
  run calls '"op":"createLabel"'
  assert_output 13
  pid=$(cat "$STUB_LOG/gh-timeout.pid")
  run kill -0 "$pid"
  assert_failure
}

@test "at least one second (times ROADMAP_WAIT_SCALE) separates two writes" {
  gh_world cronxi-like
  gh_edit 's["labels"]["acme/widgets"] = [l for l in s["labels"]["acme/widgets"] if l["name"] not in ("lesson", "parked")]'
  ROADMAP_WAIT_SCALE=1 run "$RM" bootstrap --apply
  assert_failure 3
  run python3 -I -c '
import json, sys
t = [json.loads(l)["t"] for l in open(sys.argv[1]) if json.loads(l)["op"] == "createLabel"]
print(len(t), t[1] - t[0] >= 0.95)' "$STUB_LOG/gh.jsonl"
  assert_output "2 True"
}

@test "two boards with the title: exit 1 naming both numbers, even when they sit on different pages; no write" {
  gh_world cronxi-like
  gh_edit 's["projects"].append(dict(s["projects"][0], id="PVT_8", number=8, fields=[]))'
  STUB_GH_PAGE=1 run "$RM" bootstrap --apply
  assert_failure 1
  assert_output --partial "two boards are titled"
  assert_output --partial "7"
  assert_output --partial "8"
  assert_output --partial "board.number"
  run writes
  assert_output 0
}

@test "the board is found on a later page of the owner's boards" {
  gh_world cronxi-like
  gh_edit 's["projects"] = [dict(s["projects"][0], id="PVT_%d" % n, number=n, title="Other %d" % n) for n in (1, 2, 3, 4)] + s["projects"]'
  STUB_GH_PAGE=2 run "$RM" bootstrap --apply
  assert_failure 3
  run calls '"op":"CreateProject"'
  assert_output 0
}

@test "board.number finds the board by number, and a number that does not exist exits 1" {
  gh_world cronxi-like
  sed 's/^  number: 0$/  number: 7/' project.config.yml >project.config.yml.new && mv project.config.yml.new project.config.yml
  run "$RM" bootstrap
  assert_failure 3
  run calls '"op":"ProjectByNumber"'
  assert_output 1
  sed 's/^  number: 7$/  number: 99/' project.config.yml >project.config.yml.new && mv project.config.yml.new project.config.yml
  run "$RM" bootstrap --apply
  assert_failure 1
  assert_output --partial "no board number 99"
  run writes
  assert_output 0
}

@test "labels beyond the first page of 100 are found: nothing is created twice" {
  gh_world cronxi-like
  gh_edit 'old = s["labels"]["acme/widgets"]; s["labels"]["acme/widgets"] = [{"id": 1000 + n, "name": "filler-%d" % n, "color": "ededed", "description": "", "default": False} for n in range(120)] + old'
  run "$RM" bootstrap --apply
  assert_failure 3
  run calls '"op":"createLabel"'
  assert_output 0
}

@test "a state file written for another repo or board is refused, and left as it is" {
  mkdir -p "$DATA"
  printf '{"version":1,"repo":"other/thing","board":null,"bootstrap":{}}\n' >"$DATA/state.json"
  run "$RM" bootstrap --apply
  assert_failure 1
  assert_output --partial "other/thing"
  assert_output --partial "state.json"
  run writes
  assert_output 0
  [[ "$(cat "$DATA/state.json")" == '{"version":1,"repo":"other/thing","board":null,"bootstrap":{}}' ]] || fail "the foreign state file was changed"
  printf '{"version":1,"repo":"acme/widgets","board":{"owner":"acme","number":3,"title":"Elsewhere","id":"PVT_3","url":"u"},"bootstrap":{}}\n' >"$DATA/state.json"
  run "$RM" bootstrap --apply
  assert_failure 1
  assert_output --partial "Elsewhere"
  run writes
  assert_output 0
}

@test "a corrupt state file exits 1 and is never overwritten" {
  mkdir -p "$DATA"
  printf '{"version": 1, "repo": ' >"$DATA/state.json"
  run "$RM" bootstrap --apply
  assert_failure 1
  assert_output --partial "state.json"
  [[ "$(cat "$DATA/state.json")" == '{"version": 1, "repo": ' ]] || fail "the corrupt state file was overwritten"
  run writes
  assert_output 0
}

@test "a held lock exits 1 naming the lock file, and the other run's lock stays" {
  mkdir -p "$DATA"
  echo "pid=1 started=2026-01-01T00:00:00Z" >"$DATA/.lock"
  run "$RM" bootstrap --apply
  assert_failure 1
  assert_output --partial "$DATA/.lock"
  [[ -f "$DATA/.lock" ]] || fail "the other run's lock was removed"
  run writes
  assert_output 0
}

@test "the state file records the repo and the board, and the lock is gone after a run" {
  run "$RM" bootstrap --apply
  assert_failure 3
  run python3 -I -c 'import json, sys
s = json.load(open(sys.argv[1] + "/state.json"))
print(s["repo"], s["board"]["owner"], s["board"]["number"], s["board"]["title"])' "$DATA"
  assert_output "acme/widgets acme 1 Widgets Roadmap"
  [[ ! -e "$DATA/.lock" ]] || fail "the lock was left behind after a run"
}

@test "a repository GitHub does not know exits 1" {
  sed 's#^repo: acme/widgets$#repo: acme/missing#' project.config.yml >project.config.yml.new && mv project.config.yml.new project.config.yml
  run "$RM" bootstrap --apply
  assert_failure 1
  assert_output --partial "acme/missing"
  run writes
  assert_output 0
}

@test "usage: unknown flag exits 2; invalid config exits 2 before any gh call; no gh exits 1" {
  run "$RM" bootstrap --nope
  assert_failure 2
  assert_output --partial "Usage: scripts/roadmap/roadmap.sh bootstrap"
  echo "wip_cap: yes" >>project.config.yml
  run "$RM" bootstrap
  assert_failure 2
  assert_output --partial "project.config.yml:"
  run calls '"op"'
  assert_output 0
  cp "$FIX/valid.yml" project.config.yml
  path_without gh
  run "$RM" bootstrap
  assert_failure 1
  assert_output --partial "gh is required"
}

@test "no GitHub write for a field or board change can be written: updateProjectV2Field and deleteProjectV2 never appear in roadmap.py" {
  run grep -n -E 'updateProjectV2Field|deleteProjectV2|deleteProjectV2Field' scripts/roadmap/roadmap.py
  assert_failure 1
}

@test "a mutation outside the allowlist, or a REST call outside the four routes, raises before gh runs" {
  run python3 -I - <<'PY'
import importlib.util
spec = importlib.util.spec_from_file_location("roadmap", "scripts/roadmap/roadmap.py")
rm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rm)
gh = rm.Gh()
bad = [
    ("Upd", 'mutation Upd($input: UpdateProjectV2FieldInput!) { updateProjectV2Field(input: $input) { clientMutationId } }'),
    ("Del", 'mutation Del($input: DeleteProjectV2Input!) { deleteProjectV2(input: $input) { clientMutationId } }'),
    ("Sneak", 'mutation Sneak($input: UpdateProjectV2FieldInput!) { ok: updateProjectV2Field(input: $input) { clientMutationId } }'),
    ("Two", 'mutation Two($a: CreateProjectV2Input!, $b: DeleteProjectV2Input!) { createProjectV2(input: $a) { clientMutationId } deleteProjectV2(input: $b) { clientMutationId } }'),
    ("A", 'query A { viewer { login } } mutation Second { updateProjectV2Field(input: {}) { clientMutationId } }'),
    ("Anon", 'mutation { createProjectV2(input: {}) { clientMutationId } }'),
    ("Named", 'mutation Other($i: CreateProjectV2Input!) { createProjectV2(input: $i) { clientMutationId } }'),
    ("Sub", 'subscription Sub { viewer { login } }'),
    ("Lit", 'mutation Lit { createProjectV2(input: {title: "x"}) { clientMutationId } }'),
    ("Note", 'mutation Note($i: CreateProjectV2Input!) { # updateProjectV2Field\n createProjectV2(input: $i) { clientMutationId } }'),
]
for name, doc in bad:
    try:
        gh.gql(name if name != "Named" else "Wanted", doc, {})
        print("RAN", name)
    except rm.Refused:
        print("refused", name)
for method, path in (("DELETE", "repos/acme/widgets/labels/x"), ("POST", "repos/acme/widgets/collaborators"),
                     ("GET", "repos/acme/../x/labels"), ("PATCH", "repos/acme/widgets/labels"),
                     ("GET", "user/repos")):
    try:
        gh.rest(method, path)
        print("RAN", method, path)
    except rm.Refused:
        print("refused", method, path)
# every document the module itself sends passes the check, and every mutation root it uses is allowed
import re
assert rm.ALLOWED_MUTATIONS == frozenset([
    "createProjectV2", "linkProjectV2ToRepository", "createProjectV2Field", "addProjectV2ItemById",
    "updateProjectV2ItemFieldValue", "addSubIssue", "mergePullRequest"]), sorted(rm.ALLOWED_MUTATIONS)
docs = [(n, getattr(rm, n)) for n in dir(rm) if n.startswith(("Q_", "M_"))]
assert any(n.startswith("M_") for n, _ in docs)
for n, doc in docs:
    kind, roots = rm.check_graphql(re.match(r"\s*\w+\s+(\w+)", doc).group(1), doc)
    assert kind == "query" or set(roots) <= rm.ALLOWED_MUTATIONS, n
print("module documents:", len(docs), "ok")
PY
  assert_success
  refute_output --partial "RAN"
  assert_output --partial "refused Upd"
  assert_output --partial "refused Note"
  assert_output --partial "refused DELETE repos/acme/widgets/labels/x"
  assert_output --regexp "module documents: [0-9]+ ok"
  [[ ! -s "$STUB_LOG/gh.jsonl" ]] || fail "gh was called although every document should have been refused first"
}

# ---- online check ----------------------------------------------------------------------------

@test "check on an unbootstrapped repo lists what is missing, exits 3 and writes nothing, not even a local file" {
  run "$RM" check
  assert_failure 3
  assert_output --partial "missing       label      P0"
  assert_output --partial "missing       project    Widgets Roadmap"
  assert_output --partial "Check:"
  run writes
  assert_output 0
  [[ ! -e "$DATA" ]] || fail "the check created the data directory"
}

@test "check after bootstrap still exits 3 for the Status and workflow steps, and an arranged board exits 0" {
  run "$RM" bootstrap --apply
  assert_failure 3
  : >"$STUB_LOG/gh.jsonl"
  run "$RM" check
  assert_failure 3
  assert_output --partial "[ ] Status: rename Todo to Triage"
  run writes
  assert_output 0
  # a board with every option and every workflow in place passes
  gh_world cronxi-like
  gh_edit 'f = [f for f in s["projects"][0]["fields"] if f["name"] == "Priority"][0]; f["options"].append({"id": "o_p3", "name": "p3", "color": "GRAY", "description": ""})'
  run "$RM" check
  assert_success
  assert_output --partial "Check: 0 missing"
}
