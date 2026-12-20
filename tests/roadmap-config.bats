#!/usr/bin/env bats
# template/.claude/optional/roadmap/roadmap.py: the restricted-YAML config loader (fail closed, line
# numbers), `check --offline`, `get <key>`, and `init` (copies the seeds, never overwrites).

# shellcheck disable=SC2153,SC2016  # KIT and TARGET are set by helpers.bash; literal $ in test text
load helpers
bats_require_minimum_version 1.5.0

setup() {
  isolate
  roadmap_target
}

RM=scripts/roadmap/roadmap.sh
FIX="$BATS_TEST_DIRNAME/fixtures/roadmap"

put_config() { cp "$FIX/valid.yml" project.config.yml; }

# Replace the line that equals "$1" with "$2" ("$2" may hold several lines or none).
set_line() {
  A="$1" B="$2" awk '$0 == ENVIRON["A"] { if (ENVIRON["B"] != "") print ENVIRON["B"]; next } { print }' project.config.yml >project.config.yml.new
  mv project.config.yml.new project.config.yml
}

# Number of the first line of project.config.yml that equals "$1".
line_of() { grep -n -m1 -x -F -- "$1" project.config.yml | cut -d: -f1; }

# check --offline must refuse, naming the line that equals "$1" and holding the text "$2".
refused() {
  local n
  n=$(line_of "$1")
  [[ -n "$n" ]] || fail "no line equals: $1"
  run "$RM" check --offline
  assert_failure 2
  assert_output --partial "project.config.yml:$n: "
  assert_output --partial "$2"
}

@test "a complete valid config passes check --offline" {
  put_config
  run "$RM" check --offline
  assert_success
  assert_output --partial "project.config.yml: ok"
}

@test "a missing config exits 2 and names init" {
  run "$RM" check --offline
  assert_failure 2
  assert_output --partial "project.config.yml not found"
  assert_output --partial "roadmap.sh init"
}

@test "an empty config exits 2 for the first required key, not a crash" {
  : >project.config.yml
  run "$RM" check --offline
  assert_failure 2
  assert_output --partial "project.config.yml: missing required key 'version'"
}

@test "YAML 1.1 coercion: 'wip_cap: yes' is an error, not 1 or true" {
  put_config
  set_line 'wip_cap: 3' 'wip_cap: yes'
  refused 'wip_cap: yes' "wip_cap must be a whole number"
}

@test "a string key keeps yes, on, 0777, 1e3 and ~ as the text written" {
  for v in yes on 0777 1e3 '~' null 123; do
    put_config
    set_line '  theme: pirates' "  theme: $v"
    run --separate-stderr "$RM" get fixtures.theme
    assert_success
    assert_output "$v"
  done
}

@test "a tab anywhere is an error with its line" {
  put_config
  set_line '  theme: pirates' $'\ttheme: pirates'
  refused $'\ttheme: pirates' "tab"
}

@test "anchors, aliases and tags are refused" {
  put_config
  set_line 'wip_cap: 3' 'wip_cap: &n 3'
  refused 'wip_cap: &n 3' "anchor"
  put_config
  set_line 'base_branch: main' 'base_branch: *n'
  refused 'base_branch: *n' "alias"
  put_config
  set_line 'base_branch: main' 'base_branch: !!str main'
  refused 'base_branch: !!str main' "tag"
}

@test "flow lists and flow mappings are refused" {
  put_config
  set_line '  theme: pirates' '  theme: [a, b]'
  refused '  theme: [a, b]' "flow"
  put_config
  set_line '  theme: pirates' '  theme: {a: b}'
  refused '  theme: {a: b}' "flow"
}

@test "block and folded multi-line scalars are refused" {
  put_config
  set_line '  theme: pirates' '  theme: |'
  refused '  theme: |' "multi-line"
  put_config
  set_line '  theme: pirates' '  theme: >'
  refused '  theme: >' "multi-line"
}

@test "a value continued on the next line is refused" {
  put_config
  set_line '  theme: pirates' $'  theme: pirates\n    and more'
  refused '    and more' "indent"
}

@test "a document marker is refused" {
  put_config
  {
    echo '---'
    cat project.config.yml
  } >x && mv x project.config.yml
  refused '---' "document marker"
}

@test "a duplicate key is refused at the second one, at any level" {
  put_config
  printf 'wip_cap: 4\n' >>project.config.yml
  refused 'wip_cap: 4' "duplicate key 'wip_cap'"
  put_config
  set_line '  theme: pirates' $'  theme: pirates\n  theme: cats'
  refused '  theme: cats' "duplicate key 'theme'"
}

@test "an unknown key is refused, top level and nested" {
  put_config
  printf 'bogus: 1\n' >>project.config.yml
  refused 'bogus: 1' "unknown key 'bogus'"
  put_config
  set_line '  theme: pirates' $'  theme: pirates\n  colour: red'
  refused '  colour: red' "unknown key 'colour'"
}

@test "reserved keys are refused as reserved for a later version" {
  for k in conductor auto_merge quota workspaces; do
    put_config
    printf '%s: on\n' "$k" >>project.config.yml
    refused "$k: on" "'$k' is reserved for a later version"
  done
}

@test "a {{ placeholder is refused in a value and in a comment" {
  put_config
  set_line 'repo: acme/widgets' 'repo: {{OWNER}}/widgets'
  refused 'repo: {{OWNER}}/widgets' "placeholder"
  put_config
  printf '# fill in {{X}}\n' >>project.config.yml
  refused '# fill in {{X}}' "placeholder"
}

@test "quoted scalars: escapes, a # inside quotes, a trailing comment, single quotes" {
  put_config
  set_line '  theme: pirates' '  theme: "a \"b\" \\ # c"   # trailing comment'
  run --separate-stderr "$RM" get fixtures.theme
  assert_success
  assert_output 'a "b" \ # c'
  set_line '  theme: "a \"b\" \\ # c"   # trailing comment' "  theme: 'it''s # fine'"
  run --separate-stderr "$RM" get fixtures.theme
  assert_success
  assert_output "it's # fine"
  set_line "  theme: 'it''s # fine'" '  theme: plain text # a comment'
  run --separate-stderr "$RM" get fixtures.theme
  assert_output "plain text"
}

@test "double quotes allow only \\\" and \\\\ escapes; an unterminated or trailing-junk quote is refused" {
  put_config
  set_line '  theme: pirates' '  theme: "a\nb"'
  refused '  theme: "a\nb"' "escape"
  set_line '  theme: "a\nb"' '  theme: "open'
  refused '  theme: "open' "unterminated"
  set_line '  theme: "open' '  theme: "a" b'
  refused '  theme: "a" b' "after the closing quote"
}

@test "an unquoted colon-space inside a value is refused: quote it" {
  put_config
  set_line '  theme: pirates' '  theme: a: b'
  refused '  theme: a: b' "quote"
}

@test "wrong indentation is refused" {
  put_config
  set_line '  theme: pirates' '   theme: pirates'
  refused '   theme: pirates' "indent"
}

@test "CRLF line endings and a UTF-8 byte-order mark are tolerated" {
  put_config
  awk '{ printf "%s\r\n", $0 }' project.config.yml >x
  printf '\357\273\277' | cat - x >project.config.yml
  rm x
  run --separate-stderr "$RM" get base_branch
  assert_success
  assert_output main
  run "$RM" check --offline
  assert_success
}

@test "bytes that are not UTF-8 are refused, not a traceback" {
  put_config
  printf 'repo: \377\n' >>project.config.yml
  run "$RM" check --offline
  assert_failure 2
  assert_output --partial "project.config.yml"
  refute_output --partial "Traceback"
}

@test "typed values: bad numbers, dates, names and enums are refused with their line" {
  local t
  for t in \
    'wip_cap: 3|wip_cap: 0|at least 1' \
    'wip_cap: 3|wip_cap: three|whole number' \
    '  number: 0|  number: -1|at least 0' \
    '    due: 2027-03-31|    due: 2027-13-45|YYYY-MM-DD' \
    'repo: acme/widgets|repo: widgets|owner/name' \
    'version: 1|version: 2|version must be 1' \
    '  - name: ui|  - name: has space|name' \
    '  start: "09:00"|  start: "25:00"|HH:MM' \
    '    - tue|    - funday|day' \
    '  channel: none|  channel: slack|channel' \
    'base_branch: main|base_branch: -rf|base_branch' \
    '  extract_model: haiku|  extract_model: -x|extract_model'; do
    put_config
    set_line "${t%%|*}" "$(cut -d'|' -f2 <<<"$t")"
    refused "$(cut -d'|' -f2 <<<"$t")" "$(cut -d'|' -f3 <<<"$t")"
  done
}

@test "a missing required key is refused: top level without a line, nested at its parent" {
  put_config
  set_line 'repo: acme/widgets' ''
  run "$RM" check --offline
  assert_failure 2
  assert_output --partial "project.config.yml: missing required key 'repo'"
  put_config
  set_line '  title: Widgets Roadmap' ''
  refused 'board:' "board: missing required key 'title'"
}

@test "milestone and area names must be unique" {
  put_config
  set_line '  - title: M2 Growth' '  - title: M1 First release'
  run "$RM" check --offline
  assert_failure 2
  assert_output --partial "project.config.yml:$(grep -n -x -F '  - title: M1 First release' project.config.yml | tail -1 | cut -d: -f1): "
  assert_output --partial "duplicates title"
  put_config
  set_line '  - name: ui' '  - name: api'
  run "$RM" check --offline
  assert_failure 2
  assert_output --partial "duplicates name"
}

@test "a list item that is not flat is refused; a scalar where a list goes is refused" {
  put_config
  set_line '    description: The public API' $'    description:\n      deeper: x'
  refused '      deeper: x' "indent"
  printf 'version: 1\nrepo: a/b\nareas: x\n' >project.config.yml
  refused 'areas: x' "areas must be a list"
}

@test "list items may sit at the same indent as their key" {
  put_config
  set_line '    - mon' '  - mon'
  set_line '    - tue' '  - tue'
  run --separate-stderr "$RM" get active_hours.days
  assert_success
  assert_output "mon
tue"
}

@test "get prints scalars, lists one per line, and defaults for omitted keys" {
  put_config
  run --separate-stderr "$RM" get repo
  assert_output acme/widgets
  run --separate-stderr "$RM" get board.number
  assert_output 0
  run --separate-stderr "$RM" get risk_tiers.high
  assert_output '**/auth/**
**/migrations/**'
  printf 'version: 1\nrepo: acme/w\nboard:\n  owner: acme\n  title: T\ndata_dir: ../d\n' >project.config.yml
  for kv in base_branch=main wip_cap=3 adopt.extract_model=haiku notifications.channel=none; do
    run --separate-stderr "$RM" get "${kv%%=*}"
    assert_success
    assert_output "${kv#*=}"
  done
}

@test "get refuses an unknown key, a table and a missing key with exit 2 and prints nothing on stdout" {
  put_config
  for k in nope board adopt.label_map ""; do
    run --separate-stderr "$RM" get "$k"
    assert_failure 2
    assert_output ""
  done
  run --separate-stderr "$RM" get
  assert_failure 2
}

@test "get on an invalid config exits 2 with the error on stderr and nothing on stdout" {
  put_config
  set_line 'wip_cap: 3' 'wip_cap: yes'
  run --separate-stderr "$RM" get base_branch
  assert_failure 2
  assert_output ""
  [[ "$stderr" == *"project.config.yml:"* ]]
}

@test "data_dir: relative to the main checkout, so a linked worktree gets the same directory" {
  put_config
  git add -A && git commit -qm config
  want="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/data"
  run --separate-stderr "$RM" get data_dir
  assert_output "$want"
  mkdir -p "$BATS_TEST_TMPDIR/deep"
  git worktree add -q "$BATS_TEST_TMPDIR/deep/wt" -b wt
  cd "$BATS_TEST_TMPDIR/deep/wt" || return 1
  run --separate-stderr "$RM" get data_dir
  assert_success
  assert_output "$want"
}

@test "data_dir inside the repo and not git-ignored is refused; ignored it passes" {
  put_config
  set_line 'data_dir: ../data' 'data_dir: roadmap-data'
  refused 'data_dir: roadmap-data' "git-ignored"
  echo "roadmap-data/" >>.gitignore
  run "$RM" check --offline
  assert_success
}

@test "data_dir may not be the repository itself, a parent of it, or start with ~" {
  put_config
  # shellcheck disable=SC2088  # the tilde is the point: it must stay literal
  for v in . .. ../target '~/x'; do
    set_line "$(grep '^data_dir:' project.config.yml)" "data_dir: $v"
    refused "data_dir: $v" "data_dir"
  done
}

@test "an absolute data_dir outside the repo is accepted as written" {
  put_config
  set_line 'data_dir: ../data' "data_dir: $BATS_TEST_TMPDIR/abs-data"
  run --separate-stderr "$RM" get data_dir
  assert_success
  assert_output "$(cd "$BATS_TEST_TMPDIR" && pwd -P)/abs-data"
}

@test "init copies the seeds, creating docs/ and .github/ when needed" {
  rm -rf docs
  run "$RM" init
  assert_success
  assert_output --partial "created: project.config.yml"
  assert_output --partial "created: docs/ROADMAP.md"
  assert_output --partial "created: docs/RULES.md"
  assert_output --partial "created: .github/pull_request_template.md"
  assert_output --partial "check --offline"
  cmp project.config.yml scripts/roadmap/templates/project.config.yml
  cmp docs/ROADMAP.md scripts/roadmap/templates/ROADMAP.md
  cmp docs/RULES.md scripts/roadmap/templates/RULES.md
  cmp .github/pull_request_template.md scripts/roadmap/templates/pull_request_template.md
}

@test "init skips an existing pull request template and never overwrites it" {
  mkdir -p .github
  echo "mine" >.github/pull_request_template.md
  run "$RM" init
  assert_success
  assert_output --partial "skipped: .github/pull_request_template.md exists"
  assert_equal "$(cat .github/pull_request_template.md)" mine
}

@test "init never overwrites: a second run skips all four, and an edited file keeps its edit" {
  run "$RM" init
  assert_success
  echo "# my edit" >>docs/RULES.md
  cp docs/RULES.md "$BATS_TEST_TMPDIR/rules-before"
  run "$RM" init
  assert_success
  assert_output --partial "skipped: project.config.yml exists"
  assert_output --partial "skipped: docs/ROADMAP.md exists"
  assert_output --partial "skipped: docs/RULES.md exists"
  assert_output --partial "skipped: .github/pull_request_template.md exists"
  refute_output --partial "created:"
  cmp docs/RULES.md "$BATS_TEST_TMPDIR/rules-before"
}

@test "init writes only the files that are missing" {
  echo "mine" >docs/RULES.md
  run "$RM" init
  assert_success
  assert_output --partial "skipped: docs/RULES.md exists"
  assert_output --partial "created: project.config.yml"
  assert_output --partial "created: docs/ROADMAP.md"
  run cat docs/RULES.md
  assert_output mine
}

@test "init does not write through a symlink at a destination, even a dangling one" {
  ln -s "$BATS_TEST_TMPDIR/elsewhere" project.config.yml
  run "$RM" init
  assert_success
  assert_output --partial "skipped: project.config.yml exists"
  [[ ! -e "$BATS_TEST_TMPDIR/elsewhere" ]]
}

@test "init refuses when docs is a symlink leading out of the repo, and writes nothing" {
  rm -rf docs
  mkdir "$BATS_TEST_TMPDIR/out"
  ln -s "$BATS_TEST_TMPDIR/out" docs
  run "$RM" init
  assert_failure 1
  assert_output --partial "outside the repo"
  [[ -z "$(ls "$BATS_TEST_TMPDIR/out")" ]]
}

@test "the config seed names its placeholders, passes once they are filled, and fails check until then" {
  run "$RM" init
  assert_success
  run "$RM" check --offline
  assert_failure 2
  assert_output --partial "project.config.yml:$(grep -n -m1 '{{' project.config.yml | cut -d: -f1): "
  sed -i.bak 's/{{[A-Z0-9_]*}}/x/g' project.config.yml
  rm project.config.yml.bak
  run "$RM" check --offline
  assert_success
}

@test "the seeds hold no product content and no tool names" {
  run grep -riE 'Kronos|Cronxi|needs-sam|Firebase|Conductor|Models by role|Orca|claude|codex|fable|opus|sonnet' scripts/roadmap/templates
  assert_failure 1
  run grep -c 'needs-owner' scripts/roadmap/templates/RULES.md
  assert_success
}

@test "adopt without a subcommand exits 2 with the usage line (adopt itself is tested in roadmap-adopt.bats)" {
  put_config
  run "$RM" adopt
  assert_failure 2
  assert_output --partial "Usage: scripts/roadmap/roadmap.sh adopt"
}

@test "usage mistakes exit 2: no command, an unknown command, check with an unknown flag, init with an argument" {
  for args in "" "nope" "check --nope" "init extra"; do
    # shellcheck disable=SC2086  # split the argument list on purpose
    run $RM $args
    assert_failure 2
    assert_output --partial "Usage: scripts/roadmap/roadmap.sh"
  done
}

@test "roadmap.sh run from the dormant .claude/optional/roadmap directory refuses with exit 2 and names extras.sh (F12)" {
  bash scripts/extras.sh off roadmap >/dev/null
  run .claude/optional/roadmap/roadmap.sh check --offline
  assert_failure 2
  assert_output --partial "scripts/extras.sh on roadmap"
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" = 1 ]
}
