#!/usr/bin/env bats
# cleanup.sh: remove merged, idle worktrees under .claude/worktrees and delete merged local branches. Every
# test uses real git: a target repo with a bare origin next to it, no network.

# shellcheck disable=SC2153,SC2016  # KIT and TARGET are set by helpers.bash; literal $ in test text
load helpers
bats_require_minimum_version 1.5.0

CLEAN=scripts/roadmap/cleanup.sh
FIX="$BATS_TEST_DIRNAME/fixtures/roadmap"
OLD=202001010000

setup() {
  isolate
  roadmap_target
  ORIGIN="$BATS_TEST_TMPDIR/origin.git"
  git init -q --bare "$ORIGIN"
  git remote add origin "$ORIGIN"
  git push -q -u origin main
  mkdir -p "$TARGET/.claude/worktrees"
  WT=$(cd "$TARGET/.claude/worktrees" && pwd -P) # git prints real paths (/private/var, not /var, on macOS)
}

# A worktree "$WT/$1" on a new branch (named $1 with spaces turned into hyphens), made old enough to count as idle.
mkwt() {
  git worktree add -q -b "${1// /-}" "$WT/$1" main
  age "$WT/$1"
}
age() { find "$1" -type f -exec touch -t "$OLD" {} +; }

# Everything the dry-run test must find unchanged (remote-tracking refs excluded: the fetch updates those).
snapshot() {
  git worktree list --porcelain
  git for-each-ref --format='%(refname) %(objectname)' refs/heads refs/tags
  find "$WT" -mindepth 1 -maxdepth 1 | sort
}

@test "cleanup: a merged, clean, idle, unlocked worktree under .claude/worktrees is removed, even with a space in its path" {
  mkwt "done one"
  mkwt plain
  run "$CLEAN" --apply
  assert_success
  assert_output --partial "RUN: git worktree remove $WT/done one"
  [[ ! -e "$WT/done one" && ! -e "$WT/plain" ]]
  # and its branch, no longer checked out anywhere, is deleted in the same run
  run git branch --list "done-one"
  assert_output ""
}

@test "cleanup: without --apply nothing changes in branches or worktrees, and the header says the fetch still runs" {
  mkwt plain
  git branch merged-branch
  before=$(snapshot)
  run "$CLEAN"
  assert_success
  assert_output --partial "git fetch --prune"
  assert_output --partial "would: git worktree remove $WT/plain"
  assert_output --partial "would: git branch -D -- merged-branch"
  assert_output --partial "Dry run"
  assert_equal "$(snapshot)" "$before"
}

@test "cleanup: a dry run still prunes remote-tracking branches that were deleted on origin (the fetch is --prune)" {
  git push -q origin main:gone-on-origin
  git fetch -q origin
  git -C "$ORIGIN" branch -D gone-on-origin >/dev/null
  run "$CLEAN"
  assert_success
  run git rev-parse -q --verify refs/remotes/origin/gone-on-origin
  assert_failure
}

@test "cleanup: a dirty worktree is kept" {
  mkwt dirty
  echo change >"$WT/dirty/README.md"
  run "$CLEAN" --apply
  assert_success
  [[ -d "$WT/dirty" ]]
  assert_output --partial "dirty"
}

@test "cleanup: an untracked file counts as dirty" {
  mkwt untracked
  echo x >"$WT/untracked/new.txt"
  touch -t "$OLD" "$WT/untracked/new.txt"
  run "$CLEAN" --apply
  assert_success
  [[ -d "$WT/untracked" ]]
}

@test "cleanup: a locked worktree is kept" {
  mkwt locked
  git worktree lock "$WT/locked"
  run "$CLEAN" --apply
  assert_success
  [[ -d "$WT/locked" ]]
  assert_output --partial "locked"
}

@test "cleanup: a worktree with a file touched in the last two hours is kept as active" {
  mkwt busy
  touch "$WT/busy/README.md"
  run "$CLEAN" --apply
  assert_success
  [[ -d "$WT/busy" ]]
  assert_output --partial "active"
}

@test "cleanup: a worktree whose newest file is just over two hours old is removed" {
  mkwt idle
  touch -t "$(date -v-130M +%Y%m%d%H%M 2>/dev/null || date -d '130 minutes ago' +%Y%m%d%H%M)" "$WT/idle/README.md"
  run "$CLEAN" --apply
  assert_success
  [[ ! -e "$WT/idle" ]]
}

@test "cleanup: a worktree whose branch has commits not in origin/main is kept as unmerged" {
  mkwt unmerged
  git -C "$WT/unmerged" commit -q --allow-empty -m "unpushed work"
  age "$WT/unmerged"
  run "$CLEAN" --apply
  assert_success
  [[ -d "$WT/unmerged" ]]
  assert_output --partial "unmerged"
  run git rev-parse -q --verify refs/heads/unmerged
  assert_success
}

@test "cleanup: an ignored file that is not regenerable keeps the worktree, and regenerable ignored files do not" {
  echo ".env.local" >>"$(git rev-parse --git-common-dir)/info/exclude"
  echo "node_modules/" >>"$(git rev-parse --git-common-dir)/info/exclude"
  mkwt secrets
  mkwt modules
  echo "KEY=value" >"$WT/secrets/.env.local"
  mkdir "$WT/secrets/node_modules" "$WT/modules/node_modules"
  echo x >"$WT/secrets/node_modules/a.js"
  echo x >"$WT/modules/node_modules/a.js"
  age "$WT/secrets"
  age "$WT/modules"
  run "$CLEAN" --apply
  assert_success
  [[ -d "$WT/secrets" && ! -e "$WT/modules" ]]
  assert_output --partial ".env.local"
  [[ -f "$WT/secrets/.env.local" ]]
}

@test "cleanup: cleanup.regenerable from the config extends the list of ignored files that may be lost" {
  echo ".venv/" >>"$(git rev-parse --git-common-dir)/info/exclude"
  mkwt venv
  mkdir "$WT/venv/.venv"
  echo x >"$WT/venv/.venv/pyvenv.cfg"
  age "$WT/venv"
  run "$CLEAN" --apply
  assert_success
  [[ -d "$WT/venv" ]]
  cp "$FIX/valid.yml" project.config.yml # cleanup.regenerable: node_modules, .venv
  run "$CLEAN" --apply
  assert_success
  [[ ! -e "$WT/venv" ]]
}

@test "cleanup: a worktree outside .claude/worktrees is reported and never removed, even when merged and clean" {
  git worktree add -q -b elsewhere "$BATS_TEST_TMPDIR/elsewhere" main
  age "$BATS_TEST_TMPDIR/elsewhere"
  run "$CLEAN" --apply
  assert_success
  [[ -d "$BATS_TEST_TMPDIR/elsewhere" ]]
  assert_output --partial "outside .claude/worktrees"
  run git branch --list elsewhere
  assert_output --partial "elsewhere"
}

@test "cleanup: a detached worktree is reported and kept" {
  git worktree add -q --detach "$WT/detached" main
  age "$WT/detached"
  run "$CLEAN" --apply
  assert_success
  [[ -d "$WT/detached" ]]
  assert_output --partial "detached"
}

@test "cleanup: local branches merged into origin/main are deleted, unmerged ones are kept, and a branch a worktree has checked out is kept" {
  git branch merged-one
  git checkout -q -b unmerged-local
  git commit -q --allow-empty -m "local only"
  git checkout -q -b unmerged-pushed
  git commit -q --allow-empty -m "pushed work"
  git push -q origin unmerged-pushed
  git checkout -q main
  mkwt checked-out
  echo change >"$WT/checked-out/README.md" # dirty, so its worktree and branch stay
  run "$CLEAN" --apply
  assert_success
  run git for-each-ref --format='%(refname:short)' refs/heads
  assert_output "checked-out
main
unmerged-local
unmerged-pushed"
}

@test "cleanup: a branch squash-merged into main is kept, because its commits are not ancestors of origin/main" {
  git checkout -q -b squashed
  echo feature >feature.txt
  git add feature.txt
  git commit -q -m "feature"
  git checkout -q main
  git merge -q --squash squashed
  git commit -q -m "feature (squashed)"
  git push -q origin main
  run "$CLEAN" --apply
  assert_success
  assert_output --partial "KEEP squashed"
  run git rev-parse -q --verify refs/heads/squashed
  assert_success
}

@test "cleanup: a branch merged on origin but not yet in local main is deleted, because it compares with origin/main after the fetch" {
  git checkout -q -b landed
  git commit -q --allow-empty -m "landed on origin"
  git push -q origin landed:main
  git checkout -q main
  run "$CLEAN" --apply
  assert_success
  run git rev-parse -q --verify refs/heads/landed
  assert_failure
}

@test "cleanup: base_branch from project.config.yml decides what counts as merged" {
  git push -q origin main:develop
  git checkout -q -b onlydevelop
  git commit -q --allow-empty -m "develop work"
  git push -q origin onlydevelop:develop
  git checkout -q main
  run "$CLEAN" --apply
  assert_success
  run git rev-parse -q --verify refs/heads/onlydevelop
  assert_success
  sed 's/^base_branch: main/base_branch: develop/' "$FIX/valid.yml" >project.config.yml
  run "$CLEAN" --apply
  assert_success
  run git rev-parse -q --verify refs/heads/onlydevelop
  assert_failure
}

@test "cleanup: a project.config.yml that does not parse stops it with exit 1 before anything is changed" {
  mkwt plain
  echo "wip_cap: yes" >project.config.yml
  run "$CLEAN" --apply
  assert_failure 1
  assert_output --partial "project.config.yml"
  [[ -d "$WT/plain" ]]
}

@test "cleanup: git older than 2.36 lists worktrees but removes none, and still deletes merged branches" {
  local real
  real=$(command -v git)
  mkdir "$BATS_TEST_TMPDIR/oldgit"
  printf '#!/bin/sh\nif [ "$1" = version ]; then echo "git version 2.30.0"; exit 0; fi\ncase "$*" in "worktree list"*" -z"*) echo "unknown option: -z" >&2; exit 129;; esac\nexec "%s" "$@"\n' "$real" >"$BATS_TEST_TMPDIR/oldgit/git"
  chmod +x "$BATS_TEST_TMPDIR/oldgit/git"
  mkwt plain
  git branch merged-branch
  PATH="$BATS_TEST_TMPDIR/oldgit:$PATH" run "$CLEAN" --apply
  assert_success
  assert_output --partial "older than 2.36"
  refute_output --partial "status-failed"
  [[ -d "$WT/plain" ]]
  run git rev-parse -q --verify refs/heads/merged-branch
  assert_failure
}

@test "cleanup: a failing fetch exits 1 and changes nothing" {
  mkwt plain
  git remote set-url origin "$BATS_TEST_TMPDIR/no-such-origin.git"
  run "$CLEAN" --apply
  assert_failure 1
  assert_output --partial "git fetch failed"
  [[ -d "$WT/plain" ]]
}

@test "cleanup: it finds the repo from its own location, not the caller's directory" {
  mkwt plain
  cd /
  run "$TARGET/$CLEAN" --apply
  assert_success
  [[ ! -e "$WT/plain" ]]
}

@test "cleanup: an unknown option exits 2" {
  run "$CLEAN" --backfill-reviews
  assert_failure 2
  assert_output --partial "Usage:"
}

@test "cleanup: status.showUntrackedFiles=no in the repo config does not hide an untracked file or an ignored precious file (F1)" {
  git config status.showUntrackedFiles no
  echo ".env.local" >>"$(git rev-parse --git-common-dir)/info/exclude"
  mkwt untracked
  mkwt precious
  echo x >"$WT/untracked/new.txt"
  echo "KEY=value" >"$WT/precious/.env.local"
  age "$WT/untracked"
  age "$WT/precious"
  run "$CLEAN" --apply
  assert_success
  [ -f "$WT/untracked/new.txt" ] && [ -f "$WT/precious/.env.local" ]
  assert_output --partial "dirty"
  assert_output --partial ".env.local"
}

@test "cleanup: a worktree whose git status fails is kept and reported, never read as clean (F1)" {
  mkwt broken
  local real
  real=$(command -v git)
  mkdir "$BATS_TEST_TMPDIR/failgit"
  printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = status ] && { echo "fatal: simulated status failure" >&2; exit 128; }; done\nexec "%s" "$@"\n' "$real" >"$BATS_TEST_TMPDIR/failgit/git"
  chmod +x "$BATS_TEST_TMPDIR/failgit/git"
  PATH="$BATS_TEST_TMPDIR/failgit:$PATH" run "$CLEAN" --apply
  [ -d "$WT/broken" ]
  assert_output --partial "status-failed"
}

@test "cleanup: a worktree whose .git points outside this repository's worktrees is reported and no git command runs in it (F3)" {
  mkwt evil
  local fake="$BATS_TEST_TMPDIR/fake-gitdir" marker="$BATS_TEST_TMPDIR/fsmonitor-ran"
  # a git directory the agent made up (a copy of this one, so its index exists), with a config that runs a
  # command on every `git status`
  cp -R "$(git rev-parse --git-common-dir)" "$fake"
  rm -rf "$fake/worktrees"
  printf '#!/bin/sh\ntouch "%s"\n' "$marker" >"$BATS_TEST_TMPDIR/hook.sh"
  chmod +x "$BATS_TEST_TMPDIR/hook.sh"
  git config -f "$fake/config" core.fsmonitor "$BATS_TEST_TMPDIR/hook.sh"
  printf 'gitdir: %s\n' "$fake" >"$WT/evil/.git"
  age "$WT/evil"
  run "$CLEAN" --apply
  [ ! -e "$marker" ]
  [ -d "$WT/evil" ]
  assert_output --partial "its .git does not point into this repository's worktrees"
}

@test "cleanup: a submodule inside a worktree whose config runs a command never runs it, in a dry run or with --apply" {
  mkwt withsub
  local marker="$BATS_TEST_TMPDIR/fsmonitor-ran"
  printf '#!/bin/sh\ntouch "%s"\n' "$marker" >"$BATS_TEST_TMPDIR/hook.sh"
  chmod +x "$BATS_TEST_TMPDIR/hook.sh"
  # an agent needs only to write files inside its own worktree and run a routine `git add`
  git -C "$WT/withsub" init -q sub
  git -C "$WT/withsub/sub" commit -q --allow-empty -m s
  git -C "$WT/withsub" add sub 2>/dev/null
  git -C "$WT/withsub" commit -q -m sub
  git -C "$WT/withsub/sub" config core.fsmonitor "$BATS_TEST_TMPDIR/hook.sh"
  age "$WT/withsub"
  run "$CLEAN"
  [ ! -e "$marker" ]
  run "$CLEAN" --apply
  [ ! -e "$marker" ]
  [ -d "$WT/withsub" ]
}

@test "cleanup: a worktree whose git status fails makes the run exit 1" {
  mkwt broken
  mkdir -p "$BATS_TEST_TMPDIR/failgit2"
  real=$(command -v git)
  printf '#!/bin/sh\ncase " $* " in *" status "*) exit 128 ;; esac\nexec "%s" "$@"\n' "$real" >"$BATS_TEST_TMPDIR/failgit2/git"
  chmod +x "$BATS_TEST_TMPDIR/failgit2/git"
  PATH="$BATS_TEST_TMPDIR/failgit2:$PATH" run "$CLEAN" --apply
  [ "$status" -eq 1 ]
  [ -d "$WT/broken" ]
  assert_output --partial "status-failed"
}

@test "cleanup: a worktree whose .git file points at a real admin dir that points back elsewhere is reported, not inspected (F3)" {
  mkwt a
  mkwt b
  # b's .git claims a's admin dir: the admin dir's gitdir file names a/.git, not b/.git
  admin_a=$(sed -n 's/^gitdir: //p' "$WT/a/.git")
  printf 'gitdir: %s\n' "$admin_a" >"$WT/b/.git"
  age "$WT/b"
  run "$CLEAN" --apply
  [ -d "$WT/b" ]
  assert_output --partial "its .git does not point into this repository's worktrees"
}

@test "cleanup: a dry run lists exactly the actions --apply then runs, including the branch of a worktree it would remove (F4)" {
  mkwt plain
  mkwt "with space"
  git branch merged-branch
  run "$CLEAN"
  assert_success
  assert_output --partial "would: git branch -D -- plain"
  would=$(printf '%s\n' "$output" | sed -n 's/^  would: //p')
  run "$CLEAN" --apply
  assert_success
  ran=$(printf '%s\n' "$output" | sed -n 's/^  RUN: //p')
  assert_equal "$ran" "$would"
}

@test "cleanup: a file in the repo root named like a built-in regenerable pattern does not turn the pattern into that file name (F5)" {
  echo "*-debug.log" >>"$(git rev-parse --git-common-dir)/info/exclude"
  : >npm-debug.log # the script runs in the repo root, where an unquoted *-debug.log would expand to this
  mkwt logs
  echo x >"$WT/logs/app-debug.log"
  age "$WT/logs"
  run "$CLEAN" --apply
  assert_success
  [ ! -e "$WT/logs" ]
}

@test "cleanup: run from the dormant .claude/optional/roadmap directory it refuses with exit 2 and names extras.sh (F12)" {
  bash scripts/extras.sh off roadmap >/dev/null
  run .claude/optional/roadmap/cleanup.sh
  assert_failure 2
  assert_output --partial "scripts/extras.sh on roadmap"
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" = 1 ]
}

@test "cleanup: --apply copies a kept worktree's untracked docs/reviews/*.md to the main checkout, never over an existing file, and keeps the worktree" {
  mkwt reviewed
  mkdir -p "$WT/reviewed/docs/reviews" "$TARGET/docs/reviews"
  echo "new report" >"$WT/reviewed/docs/reviews/x.md"
  echo "worktree copy" >"$WT/reviewed/docs/reviews/y.md"
  echo "main copy" >"$TARGET/docs/reviews/y.md"
  echo "not a report" >"$WT/reviewed/docs/reviews/notes.txt"
  age "$WT/reviewed"
  run "$CLEAN" --apply
  assert_success
  assert_output --partial "review reports backed up: 1"
  [[ -d "$WT/reviewed" ]] # the untracked files keep it
  assert_equal "$(cat "$TARGET/docs/reviews/x.md")" "new report"
  assert_equal "$(cat "$TARGET/docs/reviews/y.md")" "main copy"
  [[ ! -e "$TARGET/docs/reviews/notes.txt" ]]
}

@test "cleanup: a dry run prints the copy and changes nothing" {
  mkwt reviewed
  mkdir -p "$WT/reviewed/docs/reviews"
  echo "new report" >"$WT/reviewed/docs/reviews/x.md"
  age "$WT/reviewed"
  run "$CLEAN"
  assert_success
  assert_output --partial "would: cp -n"
  [[ ! -e "$TARGET/docs/reviews/x.md" ]]
}

@test "cleanup: cleanup.sh never passes --force or -f to git worktree remove" {
  run grep -nE 'worktree remove[^|;&]*( --force| -f)' "$BATS_TEST_DIRNAME/../template/.claude/optional/roadmap/cleanup.sh"
  assert_failure 1
}

@test "cleanup: a report that could not be copied is not counted as backed up, and the run fails" {
  [[ "$(id -u)" != 0 ]] || skip "root can write to a read-only directory"
  mkwt reviewed
  mkdir -p "$WT/reviewed/docs/reviews" "$TARGET/docs/reviews"
  echo "report" >"$WT/reviewed/docs/reviews/x.md"
  age "$WT/reviewed"
  chmod 555 "$TARGET/docs/reviews"
  run "$CLEAN" --apply
  chmod 755 "$TARGET/docs/reviews"
  assert_failure 1
  assert_output --partial "review reports backed up: 0"
  [[ -d "$WT/reviewed" ]]
}
