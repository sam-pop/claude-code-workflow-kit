#!/usr/bin/env bats
# roadmap.sh adopt (extract, import, freeze), run against a fake GitHub (tests/fixtures/fake_gh.py behind
# tests/stubs/gh) and a stub extractor (tests/stubs/claude). The fake's state is a JSON file the tests read
# back, and every call it gets is logged to $STUB_LOG/gh.jsonl, so "no write happened" and "no duplicate"
# are checked from GitHub's side. The doc is tests/fixtures/roadmap/todo.md; extract-*.json are what the
# model answers for it.

# shellcheck disable=SC2153,SC2016,SC2030,SC2031,SC2089,SC2090  # KIT and TARGET are set by helpers.bash; literal $ in test text
load helpers
bats_require_minimum_version 1.5.0

RM=scripts/roadmap/roadmap.sh
FIX="$BATS_TEST_DIRNAME/fixtures/roadmap"
DOC=docs/TODO.md

setup() {
  isolate
  roadmap_target
  use_stub gh claude
  cp "$FIX/valid.yml" project.config.yml
  mkdir -p docs
  cp "$FIX/todo.md" "$DOC"
  export STUB_GH_STATE="$BATS_TEST_TMPDIR/github.json"
  export ROADMAP_WAIT_SCALE=0
  DATA="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/data" # valid.yml says ../data, resolved from the main checkout
  cp "$FIX/board-new-project.json" "$STUB_GH_STATE"
  : >"$STUB_LOG/gh.jsonl"
}

# Print a Python expression over the fake GitHub's state (s; the fake saves its JSON with sorted keys). The expressions are constants and string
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

# Edit $DATA/import.json: Python statements over d (the document) and rows (its list of rows).
rows_edit() {
  python3 -I -c 'import json, sys
p = sys.argv[1]
d = json.load(open(p))
rows = d["rows"]
exec(sys.argv[2])
json.dump(d, open(p, "w"), indent=1)' "$DATA/import.json" "$1"
}

calls() { grep -c -F -- "$1" "$STUB_LOG/gh.jsonl" || true; }
writes() { calls '"mutating":true'; }

# The board and labels the import needs: bootstrap it, and add the two labels label_map points at.
board_ready() {
  run "$RM" bootstrap --apply
  assert_failure 3
  gh_edit 's["labels"]["acme/widgets"] += [{"id": 900, "name": "bug", "color": "d73a4a", "description": "", "default": False}, {"id": 901, "name": "enhancement", "color": "a2eeef", "description": "", "default": False}]'
  : >"$STUB_LOG/gh.jsonl"
}

extract_ok() {
  export STUB_CLAUDE_OUTPUT
  STUB_CLAUDE_OUTPUT=$(cat "${1:-$FIX/extract-ok.json}")
  run "$RM" adopt extract "$DOC"
  assert_success
}

# Each argument of the extractor's call $1 on its own line in brackets (long or multi-line ones as [...]).
claude_args() {
  python3 -I -c 'import sys
for a in open(sys.argv[1], "rb").read().decode().split("\0")[:-1]:
    print("[%s]" % (a if len(a) < 40 and "\n" not in a else "..."))' "$STUB_LOG/claude-$1.args"
}

ISSUES='s["issues"]["acme/widgets"]'
TITLES='[i["title"] for i in s["issues"]["acme/widgets"]]'
ITEM_VALUES='[it["values"] for it in s["projects"][0]["items"]]'

# ---------------------------------------------------------------------------------------------
# usage
# ---------------------------------------------------------------------------------------------

@test "usage mistakes exit 2 with the adopt usage line: no subcommand, an unknown one, extract without a document, import with an unknown flag, freeze without a document" {
  for args in "adopt" "adopt nope" "adopt extract" "adopt import --nope" "adopt freeze" "adopt freeze $DOC --nope"; do
    # shellcheck disable=SC2086  # split the argument list on purpose
    run "$RM" $args
    assert_failure 2
    assert_output --partial "Usage: scripts/roadmap/roadmap.sh adopt"
  done
}

# ---------------------------------------------------------------------------------------------
# extract
# ---------------------------------------------------------------------------------------------

@test "extract: runs claude -p with --model from adopt.extract_model, --tools empty and --strict-mcp-config, no --bare, in an empty directory outside the repo, the document on stdin as data between delimiters" {
  sed 's/extract_model: haiku/extract_model: mymodel/' "$FIX/valid.yml" >project.config.yml
  extract_ok
  [[ "$(cat "$STUB_LOG/claude.count")" == 1 ]]
  run claude_args 1
  assert_output --partial $'[-p]\n[--model]\n[mymodel]\n[--tools]\n[]\n[--strict-mcp-config]'
  refute_output --partial "[--bare]"
  cwd=$(cut -d' ' -f1 "$STUB_LOG/claude-1.cwd")
  [[ "$cwd" != "$(pwd -P)"* ]] || fail "extractor ran inside the repo: $cwd"
  [[ "$cwd" != "$DATA"* ]] || fail "extractor ran inside the data directory: $cwd"
  run cat "$STUB_LOG/claude-1.cwd"
  assert_output --partial "entries=0"
  [[ ! -e "$cwd" ]] || fail "the scratch directory was left behind: $cwd"
  run grep -c -E '^<<<DOCUMENT-(START|END) [0-9a-f]+>>>$' "$STUB_LOG/claude-1.stdin"
  assert_output 2
  run grep -F -c '**Fix login redirect.** After sign-in' "$STUB_LOG/claude-1.stdin"
  assert_output 1
}

@test "extract: the document text never appears in the arguments, only on stdin" {
  extract_ok
  run grep -c -a 'Fix login redirect' "$STUB_LOG/claude-1.args"
  assert_failure 1
}

@test "extract: stdout holds counts and paths only, import.json gets four rows with stable keys, and adopt-plan.md names them" {
  export STUB_CLAUDE_OUTPUT
  STUB_CLAUDE_OUTPUT=$(cat "$FIX/extract-ok.json")
  run "$RM" adopt extract "$DOC"
  assert_success
  assert_output --partial "4 rows"
  assert_output --partial "$DATA/import.json"
  assert_output --partial "$DATA/adopt-plan.md"
  refute_output --partial "Fix login"
  refute_output --partial "CSV"
  run python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
print(d["version"], len(d["rows"]), len({r["key"] for r in d["rows"]}))
r = d["rows"][2]
print(r["title"], "|", r["source"], "|", r["parent"] == d["rows"][1]["key"])' "$DATA/import.json"
  assert_output $'1 4 4\nInclude the totals row in the CSV export | docs/TODO.md | True'
  run cat "$DATA/adopt-plan.md"
  assert_output --partial "Add CSV export for the invoice list"
  assert_output --partial "Type: Feature"
}

@test "extract: both --output-format json shapes parse, structured_output and a result string holding fenced JSON" {
  extract_ok "$FIX/extract-result-shape.json"
  run python3 -I -c 'import json, sys; print(len(json.load(open(sys.argv[1]))["rows"]))' "$DATA/import.json"
  assert_output 4
}

@test "extract: an unchanged chunk is not sent again, its answer comes from extract/<chunk-sha>.json" {
  extract_ok
  run bash -c 'ls "$1"/extract/*.json | wc -l' _ "$DATA"
  assert_output --regexp '^ *1$'
  run "$RM" adopt extract "$DOC"
  assert_success
  assert_output --partial "1 chunk (0 sent to the model, 1 cached)"
  [[ "$(cat "$STUB_LOG/claude.count")" == 1 ]]
}

@test "extract: a row whose source_prefix is not in the document is rejected, listed in the plan and kept out of import.json" {
  export STUB_CLAUDE_OUTPUT
  STUB_CLAUDE_OUTPUT=$(cat "$FIX/extract-hallucinated.json")
  run "$RM" adopt extract "$DOC"
  assert_success
  assert_output --partial "4 rows"
  assert_output --partial "1 rejected"
  run grep -c 'Migrate the billing database' "$DATA/import.json"
  assert_failure 1
  run cat "$DATA/adopt-plan.md"
  assert_output --partial "Rejected by extract"
  assert_output --partial "Migrate the billing database"
  assert_output --partial "source_prefix is not in docs/TODO.md"
}

@test "extract: running it again keeps the owner's edits to existing rows and adds no duplicate" {
  extract_ok
  rows_edit 'rows[0]["title"] = "Edited by the owner"; rows[0]["priority"] = "P0"; rows[3]["skip"] = True'
  rm -rf "$DATA/extract" # forget the cache so the model answers again
  export STUB_CLAUDE_OUTPUT
  STUB_CLAUDE_OUTPUT=$(cat "$FIX/extract-ok.json")
  run "$RM" adopt extract "$DOC"
  assert_success
  assert_output --partial "0 new, 4 kept"
  run python3 -I -c 'import json, sys
rows = json.load(open(sys.argv[1]))["rows"]
print(len(rows), rows[0]["title"], rows[0]["priority"], rows[3].get("skip"))' "$DATA/import.json"
  assert_output "4 Edited by the owner P0 True"
}

@test "extract: a row the document gained since is added, in document order, after the owner's rows" {
  extract_ok
  python3 -I - "$FIX/extract-ok.json" "$BATS_TEST_TMPDIR/more.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["structured_output"]["rows"].append({"title": "Dark mode for the settings screen", "body": "", "source_prefix": "Dark mode for the settings screen",
    "labels": [], "milestone": None, "priority": None, "effort": None, "workstream": None, "parent_prefix": None})
json.dump(d, open(sys.argv[2], "w"))
PY
  rm -rf "$DATA/extract"
  export STUB_CLAUDE_OUTPUT
  STUB_CLAUDE_OUTPUT=$(cat "$BATS_TEST_TMPDIR/more.json")
  run "$RM" adopt extract "$DOC"
  assert_success
  assert_output --partial "1 new, 4 kept"
  run python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["rows"][-1]["title"])' "$DATA/import.json"
  assert_output "Dark mode for the settings screen"
}

@test "extract: an answer that is not the rows exits 1, names the chunk, caches nothing and leaves import.json alone" {
  export STUB_CLAUDE_OUTPUT='{"type":"result","is_error":false,"result":"Sorry, I cannot do that."}'
  run "$RM" adopt extract "$DOC"
  assert_failure 1
  assert_output --partial "docs/TODO.md"
  assert_output --partial "chunk 1"
  [[ ! -e "$DATA/import.json" ]]
  run bash -c 'ls "$1"/extract/*.json 2>/dev/null | wc -l' _ "$DATA"
  assert_output --regexp '^ *0$'
}

@test "extract: claude reporting an error exits 1 with its message and writes nothing" {
  export STUB_CLAUDE_OUTPUT
  STUB_CLAUDE_OUTPUT=$(cat "$FIX/extract-error.json")
  run "$RM" adopt extract "$DOC"
  assert_failure 1
  assert_output --partial "Credit balance is too low"
  [[ ! -e "$DATA/import.json" ]]
}

@test "extract: claude exiting non-zero exits 1 and the lock is released" {
  export STUB_CLAUDE_OUTPUT='{}'
  export STUB_CLAUDE_EXIT=3
  run "$RM" adopt extract "$DOC"
  assert_failure 1
  [[ ! -e "$DATA/.lock" ]]
}

@test "extract: no claude on PATH exits 1 naming it, before anything is written" {
  path_without claude
  run "$RM" adopt extract "$DOC"
  assert_failure 1
  assert_output --partial "claude"
  [[ ! -e "$DATA" ]]
}

@test "extract: a missing document, a directory and a path outside the repo exit 2 before claude runs" {
  mkdir -p "$BATS_TEST_TMPDIR/outside"
  echo "- x" >"$BATS_TEST_TMPDIR/outside/x.md"
  ln -s "$BATS_TEST_TMPDIR/outside/x.md" docs/link.md
  for d in docs/nope.md docs ../outside/x.md docs/link.md; do
    run "$RM" adopt extract "$d"
    assert_failure 2
  done
  [[ ! -e "$STUB_LOG/claude.count" ]]
}

@test "extract: a held lock exits 1 naming the lock file and nothing is sent" {
  mkdir -p "$DATA"
  echo "pid=1 started=now" >"$DATA/.lock"
  export STUB_CLAUDE_OUTPUT
  STUB_CLAUDE_OUTPUT=$(cat "$FIX/extract-ok.json")
  run "$RM" adopt extract "$DOC"
  assert_failure 1
  assert_output --partial "$DATA/.lock"
  [[ ! -e "$STUB_LOG/claude.count" ]]
}

@test "extract: a long document is cut into chunks at blank lines and every chunk is sent once, each with only its own text" {
  python3 -I - "$DOC" <<'PY'
import sys
with open(sys.argv[1], "w") as f:
    f.write("# Open items\n\n")
    for i in range(1, 401):
        f.write("- Item number %d describes some work that is needed here and now, in enough words to fill space.\n\n" % i)
PY
  export STUB_CLAUDE_OUTPUT='{"rows": []}'
  run "$RM" adopt extract "$DOC"
  assert_success
  n=$(cat "$STUB_LOG/claude.count")
  ((n >= 3)) || fail "expected several chunks, got $n"
  assert_output --partial "$n chunks ($n sent to the model, 0 cached)"
  # every item is in exactly one chunk, whole
  total=$(cat "$STUB_LOG"/claude-*.stdin | grep -c -E '^- Item number [0-9]+ describes')
  [[ "$total" == 400 ]] || fail "items sent: $total"
}

@test "extract: titles from the model stay data, never reach a shell" {
  extract_ok "$FIX/extract-shell.json"
  run python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["rows"][0]["title"])' "$DATA/import.json"
  assert_output '$(touch pwned) `touch pwned2` ; touch pwned3'
  run find "$BATS_TEST_TMPDIR" -name 'pwned*'
  assert_output ""
}

# ---------------------------------------------------------------------------------------------
# import
# ---------------------------------------------------------------------------------------------

@test "import: a dry run makes zero GitHub writes, writes no state, and puts the plan in adopt-plan.md with counts on stdout" {
  board_ready
  extract_ok
  : >"$STUB_LOG/gh.jsonl"
  run "$RM" adopt import
  assert_success
  assert_output --partial "dry run"
  assert_output --partial "4 to create"
  assert_output --partial "$DATA/adopt-plan.md"
  refute_output --partial "Fix login"
  run writes
  assert_output 0
  [[ ! -e "$DATA/import.state.json" ]]
  [[ ! -e "$DATA/.lock" ]]
  run cat "$DATA/adopt-plan.md"
  assert_output --partial "would create"
  assert_output --partial "Fix login redirect after sign-in"
}

@test "import --apply creates one issue per row with its mapped labels and milestone, a board item, the field values and the parent link" {
  board_ready
  extract_ok
  run "$RM" adopt import --apply
  assert_success
  assert_output --partial "4 created"
  run gh_state "$TITLES"
  assert_output "['Fix login redirect after sign-in', 'Add CSV export for the invoice list', 'Include the totals row in the CSV export', 'Rotate the staging API key']"
  run gh_state '[[l["name"] for l in i["labels"]] for i in s["issues"]["acme/widgets"]]'
  assert_output "[['bug'], ['enhancement'], [], []]"
  run gh_state '[i["milestone"] for i in s["issues"]["acme/widgets"]]'
  assert_output "[1, None, None, None]"
  run gh_state "$ITEM_VALUES"
  assert_output "[{'Effort': 'S', 'Priority': 'P1'}, {'Effort': 'M', 'Priority': 'P2', 'Workstream': 'Billing'}, {}, {'Effort': 'S', 'Priority': 'P3'}]"
  run gh_state 's["subissues"]'
  assert_output "[['I_2', 'I_3']]"
  run gh_state "len(s['projects'][0]['items'])"
  assert_output 4
  # the body keeps the model's text and ends with the hidden marker the reconcile step looks for
  run gh_state '[i["body"] for i in s["issues"]["acme/widgets"]][0]'
  assert_output --partial "Seen on Safari."
  assert_output --partial 'Adopted from `docs/TODO.md`'
  assert_output --regexp '<!-- roadmap-adopt:[A-Za-z0-9._:-]+ -->$'
  [[ ! -e "$DATA/.lock" ]]
}

@test "import --apply twice: the second run makes zero GitHub writes" {
  board_ready
  extract_ok
  run "$RM" adopt import --apply
  assert_success
  : >"$STUB_LOG/gh.jsonl"
  run "$RM" adopt import --apply
  assert_success
  assert_output --partial "0 created, 4 already imported"
  run writes
  assert_output 0
}

@test "import: a label the config does not map exits 2 naming it, before any call to GitHub" {
  board_ready
  extract_ok
  rows_edit 'rows[0]["labels"] = ["bug", "weird label"]'
  : >"$STUB_LOG/gh.jsonl"
  run "$RM" adopt import --apply
  assert_failure 2
  assert_output --partial "weird label"
  assert_output --partial "adopt.label_map"
  [[ ! -s "$STUB_LOG/gh.jsonl" ]] || fail "gh was called before the labels were checked"
  [[ ! -e "$DATA/import.state.json" ]]
}

@test "import: a label that maps to nothing on GitHub exits 1 before any write" {
  board_ready
  gh_edit 's["labels"]["acme/widgets"] = [l for l in s["labels"]["acme/widgets"] if l["name"] != "enhancement"]'
  extract_ok
  run "$RM" adopt import --apply
  assert_failure 1
  assert_output --partial "enhancement"
  run writes
  assert_output 0
}

@test "import: a label mapped to empty text is dropped and the kit's own labels pass through" {
  board_ready
  sed 's/^    bug: bug$/    bug: ""/' "$FIX/valid.yml" >project.config.yml
  extract_ok
  rows_edit 'rows[1]["labels"] = ["Type: Feature", "tech-debt", "area:api"]'
  run "$RM" adopt import --apply
  assert_success
  run gh_state '[[l["name"] for l in i["labels"]] for i in s["issues"]["acme/widgets"]][:2]'
  assert_output "[[], ['enhancement', 'tech-debt', 'area:api']]"
}

@test "import: a Status option the board lacks exits 1 naming it, before any write" {
  board_ready
  extract_ok
  rows_edit 'rows[0]["status"] = "Triage"'
  run "$RM" adopt import --apply
  assert_failure 1
  assert_output --partial "Status has no option Triage"
  run writes
  assert_output 0
}

@test "import: a milestone the repo lacks exits 1 naming it, before any write" {
  board_ready
  extract_ok
  rows_edit 'rows[0]["milestone"] = "M9 Nowhere"'
  run "$RM" adopt import --apply
  assert_failure 1
  assert_output --partial "M9 Nowhere"
  run writes
  assert_output 0
}

@test "import: no board yet exits 1 and says to bootstrap" {
  gh_edit 's["labels"]["acme/widgets"] = [{"id": 900, "name": "bug", "color": "d73a4a", "description": "", "default": False}, {"id": 901, "name": "enhancement", "color": "a2eeef", "description": "", "default": False}]'
  extract_ok
  run "$RM" adopt import --apply
  assert_failure 1
  assert_output --partial "bootstrap"
  run writes
  assert_output 0
}

@test "import: a crash on the fifth field set, then a rerun, leaves four issues, four items and every value set" {
  board_ready
  extract_ok
  STUB_GH_FAIL='SetField:5+:502' run "$RM" adopt import --apply
  assert_failure 1
  assert_output --partial "gave up after 5 attempts"
  run gh_state "len($ISSUES)"
  assert_output 2
  run "$RM" adopt import --apply
  assert_success
  run gh_state "$TITLES"
  assert_output "['Fix login redirect after sign-in', 'Add CSV export for the invoice list', 'Include the totals row in the CSV export', 'Rotate the staging API key']"
  run gh_state "$ITEM_VALUES"
  assert_output "[{'Effort': 'S', 'Priority': 'P1'}, {'Effort': 'M', 'Priority': 'P2', 'Workstream': 'Billing'}, {}, {'Effort': 'S', 'Priority': 'P3'}]"
  run gh_state 's["subissues"]'
  assert_output "[['I_2', 'I_3']]"
  # the first two rows were not created or added to the board a second time
  run calls '"op":"createIssue"'
  assert_output 4
  run calls '"op":"AddItem"'
  assert_output 4
}

@test "import: a create whose answer was lost is found again by its body marker, not created twice" {
  board_ready
  extract_ok
  STUB_GH_FAIL='createIssue:2:502:applied' run "$RM" adopt import --apply
  assert_success
  run gh_state "$TITLES"
  assert_output "['Fix login redirect after sign-in', 'Add CSV export for the invoice list', 'Include the totals row in the CSV export', 'Rotate the staging API key']"
  run calls '"op":"createIssue"'
  assert_output 4
  run calls '"op":"listIssues"'
  assert_output 1
}

@test "import: a run that died after GitHub made the issue but before the state was saved reconciles by the marker on the next run" {
  board_ready
  extract_ok
  STUB_GH_FAIL='createIssue:2:502:applied,listIssues:1+:502' run "$RM" adopt import --apply
  assert_failure 1
  run gh_state "len($ISSUES)"
  assert_output 2
  run python3 -I -c 'import json, sys
rows = json.load(open(sys.argv[1]))["rows"]
print(sorted(("create_started" in r, "number" in r) for r in rows.values()))' "$DATA/import.state.json"
  assert_output "[(False, True), (True, False)]" # row 1 is done; row 2 was started and its answer never arrived
  export STUB_GH_FAIL=
  run "$RM" adopt import --apply
  assert_success
  run gh_state "$TITLES"
  assert_output "['Fix login redirect after sign-in', 'Add CSV export for the invoice list', 'Include the totals row in the CSV export', 'Rotate the staging API key']"
  run calls '"op":"createIssue"'
  assert_output 4
}

@test "import: an issue someone else made with a copy of the marker is never taken for the lost one" {
  board_ready
  extract_ok
  STUB_GH_FAIL='createIssue:2:502:applied,listIssues:1+:502' run "$RM" adopt import --apply
  assert_failure 1
  # another account copies the body of the issue import made (its marker included) into a new issue
  gh_edit 'items = s["issues"]["acme/widgets"]
ours = items[-1]
fake = dict(ours, number=ours["number"] + 100, id=ours["id"] + 100, node_id="I_spoof", html_url=ours["html_url"] + "00", title="spoof", user={"login": "someone-else"})
items.insert(0, fake)'
  # the marker is not guessable from the row: it carries a random part kept only in the state file
  run python3 -I -c 'import json, sys
st = json.load(open(sys.argv[1]))
print(any(len(r.get("nonce", "")) >= 16 for r in st["rows"].values()))' "$DATA/import.state.json"
  assert_output True
  export STUB_GH_FAIL=
  run "$RM" adopt import --apply
  assert_success
  run python3 -I -c 'import json, sys
st = json.load(open(sys.argv[1]))
print(sorted(r["number"] for r in st["rows"].values()))' "$DATA/import.state.json"
  refute_output --partial "102"
  run calls '"op":"createIssue"'
  assert_output 4
}

@test "import: an older issue edited to end with the marker is never taken for the lost one" {
  board_ready
  extract_ok
  STUB_GH_FAIL='createIssue:2:502:applied,listIssues:1+:502' run "$RM" adopt import --apply
  assert_failure 1
  # someone edits an issue they opened long ago (lower number, old created_at) to end with the body import sent;
  # the since= filter matches on update time, so GitHub still lists it
  gh_edit 'items = s["issues"]["acme/widgets"]
ours = items[-1]
old = dict(ours, number=0, id=4999, node_id="I_old", html_url=ours["html_url"] + "0", title="old", created_at="2020-01-01T00:00:00Z", updated_at="2999-01-01T00:00:00Z", user={"login": "someone-else"})
items.insert(0, old)'
  export STUB_GH_FAIL=
  run "$RM" adopt import --apply
  assert_success
  run python3 -I -c 'import json, sys
st = json.load(open(sys.argv[1]))
print(sorted(r["node_id"] for r in st["rows"].values()))' "$DATA/import.state.json"
  refute_output --partial "I_old"
  run calls '"op":"createIssue"'
  assert_output 4
}

@test "import: a marker that is only quoted inside a body, not ending it, does not count" {
  board_ready
  extract_ok
  STUB_GH_FAIL='createIssue:2:502:applied,listIssues:1+:502' run "$RM" adopt import --apply
  assert_failure 1
  gh_edit 'items = s["issues"]["acme/widgets"]
items[-1]["body"] = items[-1]["body"] + "\nquoted afterwards"'
  export STUB_GH_FAIL=
  run "$RM" adopt import --apply
  assert_success
  # the doctored issue is not reconciled, so the row is created again
  run calls '"op":"createIssue"'
  assert_output 5
}

@test "import: a held lock exits 1 naming the lock file and makes no GitHub write" {
  board_ready
  extract_ok
  echo "pid=1 started=now" >"$DATA/.lock"
  run "$RM" adopt import --apply
  assert_failure 1
  assert_output --partial "$DATA/.lock"
  run writes
  assert_output 0
}

@test "import: the lock is released when the run fails" {
  board_ready
  extract_ok
  STUB_GH_FAIL='SetField:1+:502' run "$RM" adopt import --apply
  assert_failure 1
  [[ ! -e "$DATA/.lock" ]]
}

@test "import: a title with shell syntax reaches GitHub verbatim and no command runs" {
  board_ready
  extract_ok "$FIX/extract-shell.json"
  rows_edit 'rows[1]["body"] = "$(touch pwned4)"'
  run "$RM" adopt import --apply
  assert_success
  run gh_state "${ISSUES}[0]['title']"
  assert_output '$(touch pwned) `touch pwned2` ; touch pwned3'
  run gh_state "${ISSUES}[1]['body']"
  assert_output --partial '$(touch pwned4)'
  run find "$BATS_TEST_TMPDIR" -name 'pwned*'
  assert_output ""
}

@test "import: rows written by hand work without extract, with an existing issue number as the parent" {
  board_ready
  gh_edit 's["issues"]["acme/widgets"].append({"number": 7, "id": 7007, "node_id": "I_7", "html_url": "https://github.com/acme/widgets/issues/7", "title": "Epic", "body": "", "state": "open", "labels": [], "milestone": None, "user": {"login": "tester"}, "created_at": "2020-01-01T00:00:00Z"})'
  mkdir -p "$DATA"
  cat >"$DATA/import.json" <<'JSON'
{"version": 1, "rows": [
  {"key": "hand-1", "title": "Written by hand", "body": "Typed into import.json.", "labels": ["bug"], "priority": "P2", "parent": 7},
  {"key": "hand-2", "title": "A child of the first", "parent": "hand-1"}
]}
JSON
  run "$RM" adopt import --apply
  assert_success
  run gh_state 's["subissues"]'
  assert_output "[['I_7', 'I_1'], ['I_1', 'I_2']]"
}

@test "import: a row with no title, an unknown key, a duplicate key, an unknown parent or a parent cycle exits 2 naming the row, before any call to GitHub" {
  board_ready
  mkdir -p "$DATA"
  bad() {
    printf '%s\n' "$1" >"$DATA/import.json"
    run "$RM" adopt import --apply
    assert_failure 2
    assert_output --partial "$2"
    [[ ! -s "$STUB_LOG/gh.jsonl" ]] || fail "gh was called for invalid rows"
  }
  bad '{"version": 1, "rows": [{"key": "a"}]}' "title"
  bad '{"version": 1, "rows": [{"key": "a", "title": "T", "nope": 1}]}' "nope"
  bad '{"version": 1, "rows": [{"key": "a", "title": "T"}, {"key": "a", "title": "U"}]}' "duplicate"
  bad '{"version": 1, "rows": [{"key": "a", "title": "T", "parent": "zzz"}]}' "zzz"
  bad '{"version": 1, "rows": [{"key": "a", "title": "T", "parent": "b"}, {"key": "b", "title": "U", "parent": "a"}]}' "cycle"
  bad '{"version": 1, "rows": [{"key": "a", "title": "T", "priority": "P9"}]}' "priority"
  bad '{"version": 1, "rows": [{"key": "bad key!", "title": "T"}]}' "key"
  bad 'not json' "import.json"
}

@test "import: a skipped row is not created, and a row whose parent is skipped exits 2" {
  board_ready
  extract_ok
  rows_edit 'rows[3]["skip"] = True'
  run "$RM" adopt import --apply
  assert_success
  assert_output --partial "3 created"
  assert_output --partial "1 skipped"
  run gh_state "len($ISSUES)"
  assert_output 3
  rows_edit 'rows[1]["skip"] = True'
  run "$RM" adopt import --apply
  assert_failure 2
  assert_output --partial "parent"
}

@test "import: state from another repo or board is refused and not overwritten" {
  board_ready
  extract_ok
  run "$RM" adopt import --apply
  assert_success
  python3 -I -c 'import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["repo"] = "other/repo"
json.dump(d, open(p, "w"))' "$DATA/import.state.json"
  before=$(cat "$DATA/import.state.json")
  run "$RM" adopt import --apply
  assert_failure 1
  assert_output --partial "other/repo"
  [[ "$(cat "$DATA/import.state.json")" == "$before" ]]
}

@test "import: corrupt state exits 1 and is never overwritten" {
  board_ready
  extract_ok
  echo "{not json" >"$DATA/import.state.json"
  run "$RM" adopt import --apply
  assert_failure 1
  [[ "$(cat "$DATA/import.state.json")" == "{not json" ]]
}

# ---------------------------------------------------------------------------------------------
# freeze
# ---------------------------------------------------------------------------------------------

imported() {
  board_ready
  extract_ok
  run "$RM" adopt import --apply
  assert_success
}

@test "freeze: a dry run leaves the document byte-identical, writes only freeze-plan.md in the data directory, and prints counts and paths" {
  imported
  run "$RM" adopt freeze "$DOC"
  assert_success
  assert_output --partial "dry run"
  assert_output --partial "4 linked, 2 unmatched, 0 skipped"
  assert_output --partial "$DATA/freeze-plan.md"
  refute_output --partial "Fix login"
  cmp "$DOC" "$FIX/todo.md"
  [[ -f "$DATA/freeze-plan.md" ]]
}

@test "freeze --apply: one banner under the title, each matched entry links its issue, unmatched list items are tagged, other lines are untouched" {
  imported
  run "$RM" adopt freeze "$DOC" --apply
  assert_success
  assert_output --partial "4 linked, 2 unmatched, 0 skipped"
  run grep -c -F '<!-- roadmap-frozen -->' "$DOC"
  assert_output 1
  [[ "$(sed -n 1p "$DOC")" == "# Open items" ]]
  [[ "$(sed -n 3p "$DOC")" == "<!-- roadmap-frozen -->" ]]
  run sed -n 4p "$DOC"
  assert_output --regexp '^> \*\*Frozen [0-9]{4}-[0-9]{2}-[0-9]{2}\.\*\* The live backlog is the \[Widgets Roadmap\]\(https://github.com/orgs/acme/projects/1\) board'
  run grep -F -x -- '- → [#1](https://github.com/acme/widgets/issues/1) **Fix login redirect.** After sign-in the user lands on a blank page when the return URL has a query string. Seen on Safari.' "$DOC"
  assert_success
  run grep -F -x -- '- → [#2](https://github.com/acme/widgets/issues/2) **Add CSV export** for the invoice list. Needs a size cap before it ships. (billing)' "$DOC"
  assert_success
  run grep -F -x -- '  - → [#3](https://github.com/acme/widgets/issues/3) Include the totals row.' "$DOC"
  assert_success
  run grep -F -x -- '- → [#4](https://github.com/acme/widgets/issues/4) Rotate the staging API key; only the owner has console access.' "$DOC"
  assert_success
  run grep -F -x -- '- → _not yet an issue_ Done last week: moved the logs to the new bucket.' "$DOC"
  assert_success
  run grep -F -x -- '- → _not yet an issue_ Dark mode for the settings screen' "$DOC"
  assert_success
  run grep -F -x -- 'Notes that are not entries. Keep this paragraph as it is.' "$DOC"
  assert_success
  run grep -F -x -- '## Later' "$DOC"
  assert_success
}

@test "freeze --apply twice: the second run leaves the document byte-identical and adds no second banner" {
  imported
  run "$RM" adopt freeze "$DOC" --apply
  assert_success
  cp "$DOC" "$BATS_TEST_TMPDIR/frozen-once.md"
  run "$RM" adopt freeze "$DOC" --apply
  assert_success
  assert_output --partial "0 linked, 0 unmatched"
  cmp "$DOC" "$BATS_TEST_TMPDIR/frozen-once.md"
  run grep -c -F 'roadmap-frozen' "$DOC"
  assert_output 1
}

@test "freeze: a skipped row's entry is tagged not migrated, and its tag is not repeated on a second run" {
  board_ready
  extract_ok
  rows_edit 'rows[3]["skip"] = True'
  run "$RM" adopt import --apply
  assert_success
  run "$RM" adopt freeze "$DOC" --apply
  assert_success
  assert_output --partial "3 linked, 2 unmatched, 1 skipped"
  run grep -F -x -- '- → _not migrated_ Rotate the staging API key; only the owner has console access.' "$DOC"
  assert_success
}

@test "freeze: a row with no issue yet exits 1 naming the import step and changes nothing" {
  extract_ok
  run "$RM" adopt freeze "$DOC" --apply
  assert_failure 1
  assert_output --partial "adopt import"
  cmp "$DOC" "$FIX/todo.md"
}

@test "freeze: a document none of the rows came from exits 2 and changes nothing" {
  imported
  echo "- something" >docs/OTHER.md
  run "$RM" adopt freeze docs/OTHER.md --apply
  assert_failure 2
  assert_output --partial "docs/OTHER.md"
  [[ "$(cat docs/OTHER.md)" == "- something" ]]
}

@test "freeze: the file mode and CRLF line endings are kept" {
  imported
  chmod 640 "$DOC"
  python3 -I -c 'import sys
p = sys.argv[1]
t = open(p, newline="").read().replace("\r\n", "\n").replace("\n", "\r\n")
open(p, "w", newline="").write(t)' "$DOC"
  run "$RM" adopt freeze "$DOC" --apply
  assert_success
  run python3 -I -c 'import os, sys
t = open(sys.argv[1], "rb").read()
print(t.count(b"\r\n") == t.count(b"\n"), oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$DOC"
  assert_output "True 0o640"
}

@test "freeze: a held lock exits 1 and leaves the document alone" {
  imported
  echo "pid=1 started=now" >"$DATA/.lock"
  run "$RM" adopt freeze "$DOC" --apply
  assert_failure 1
  assert_output --partial "$DATA/.lock"
  cmp "$DOC" "$FIX/todo.md"
}

# A document whose second entry's text is the start of the first entry's, imported with rows[0] and rows[1] in the
# order given ("long first" or "short first"), then frozen.
prefix_entries() {
  board_ready
  extract_ok
  printf '# Open items\n\n- Fix login flow properly\n- Fix login\n' >"$DOC"
  if [ "$1" = "long first" ]; then
    rows_edit 'rows[0]["source_prefix"] = "Fix login flow properly"; rows[1]["source_prefix"] = "Fix login"; del rows[2:]'
  else
    rows_edit 'rows[0]["source_prefix"] = "Fix login"; rows[1]["source_prefix"] = "Fix login flow properly"; del rows[2:]'
  fi
  run "$RM" adopt import --apply
  assert_success
  run "$RM" adopt freeze "$DOC" --apply
  assert_success
}

@test "freeze: an entry whose text is the start of an earlier entry gets its own line, not the earlier entry's (F13)" {
  prefix_entries "long first"
  assert_output --partial "2 linked, 0 unmatched"
  run grep -F -x -- '- → [#1](https://github.com/acme/widgets/issues/1) Fix login flow properly' "$DOC"
  assert_success
  run grep -F -x -- '- → [#2](https://github.com/acme/widgets/issues/2) Fix login' "$DOC"
  assert_success
}

@test "freeze: the same two entries link correctly when the shorter one is listed first among the rows (F13)" {
  prefix_entries "short first"
  assert_output --partial "2 linked, 0 unmatched"
  run grep -F -x -- '- → [#2](https://github.com/acme/widgets/issues/2) Fix login flow properly' "$DOC"
  assert_success
  run grep -F -x -- '- → [#1](https://github.com/acme/widgets/issues/1) Fix login' "$DOC"
  assert_success
}
