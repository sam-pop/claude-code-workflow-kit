#!/usr/bin/env bash
# Tidy a repo's worktrees and local branches once their work has landed on the base branch.
# Usage: scripts/roadmap/cleanup.sh [--apply]
# A dry run by default: it prints what it would do and changes nothing, except that it still runs
# `git fetch --prune origin`, which updates the remote-tracking branches (the base branch is read from origin).
# With --apply it does the safe actions listed in the report:
#   - remove a worktree under <repo>/.claude/worktrees/ whose branch is merged into origin/<base>, that has no
#     uncommitted or untracked files, is not locked, has had no file touched for 2 hours, and holds no ignored file
#     that exists nowhere else (build output and dependency folders do not count; cleanup.regenerable in
#     project.config.yml adds more). Every other worktree is only reported.
#   - delete a local branch that is an ancestor of origin/<base> and that no worktree has checked out. A branch
#     that was squash-merged is not an ancestor, so it is kept: delete it by hand.
#   - copy the untracked docs/reviews/*.md of every inspected worktree into the main checkout's docs/reviews/ first
#     (cp -n: an existing file is never overwritten), so a review report is never lost with a worktree; the worktree
#     itself is kept while it holds an untracked file.
#   - run `git worktree prune`.
# <base> is base_branch in project.config.yml, else main. Nothing remote is ever changed. With git older than 2.36
# (no NUL-separated worktree list) worktrees are listed but none is removed.
# A worktree is only inspected when its .git file names this repository's own admin directory for it and that
# directory names the worktree back; otherwise it is reported and no git command runs in it. Its status is read
# with --git-dir and --work-tree, so a config the worktree carries cannot run a command, and with
# --untracked-files=normal, so status.showUntrackedFiles=no cannot hide a file, and --ignore-submodules=all, so a
# submodule's own config is never read (git worktree remove refuses a worktree with submodules anyway). A failing git
# status keeps the worktree and makes the run exit 1.
# Needs bash 3.2 or later, git, and python3 when project.config.yml exists. macOS and Linux userland.
# Exit codes: 0 done; 1 a git step failed or project.config.yml is invalid; 2 usage, or run from the dormant
# .claude/optional/roadmap directory.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) || exit 1
case "$here" in
  */.claude/optional/roadmap)
    echo "cleanup.sh: the roadmap module is off; run scripts/extras.sh on roadmap first" >&2
    exit 2
    ;;
esac
cd "$here/../.." || exit 1

APPLY=0
for a in "$@"; do
  case "$a" in
    --apply) APPLY=1 ;;
    *)
      echo "Usage: scripts/roadmap/cleanup.sh [--apply]" >&2
      exit 2
      ;;
  esac
done

STATUS=0
say() { printf '%s\n' "$*"; }
fail() {
  say "  FAILED: $*"
  STATUS=1
}
# act <command...>: run it with --apply, else say that it would run.
act() {
  if [ "$APPLY" = 1 ]; then
    say "  RUN: $*"
    "$@" || fail "$*"
  else
    say "  would: $*"
  fi
}

# --- configuration ------------------------------------------------------------------------------------
BASE=main
REGEN_CONFIG=""
if [ -e project.config.yml ]; then
  command -v python3 >/dev/null || {
    echo "cleanup.sh: python3 is required to read project.config.yml" >&2
    exit 1
  }
  BASE=$(python3 -I "$here/roadmap.py" get base_branch) || {
    echo "cleanup.sh: project.config.yml is not valid; nothing was changed" >&2
    exit 1
  }
  REGEN_CONFIG=$(python3 -I "$here/roadmap.py" get cleanup.regenerable) || {
    echo "cleanup.sh: cleanup.regenerable in project.config.yml could not be read; nothing was changed" >&2
    exit 1
  }
fi

# Ignored files that are safe to lose with a worktree: they are rebuilt by the project's own tools. One glob per
# line, read line by line, so a file in this directory named like a pattern cannot replace it.
REGEN_ALL=$(
  printf '%s\n' node_modules .next .nuxt .turbo coverage '*.tsbuildinfo' next-env.d.ts '*-debug.log' __pycache__ '*.pyc' \
    .pytest_cache .mypy_cache .ruff_cache .DS_Store
  printf '%s\n' "$REGEN_CONFIG"
)

# wt_admin <worktree>: print the admin directory of this repository that the worktree's .git file names, when that
# directory lies under <common git dir>/worktrees and its gitdir file names the worktree's own .git back. Fails (and
# prints nothing) otherwise: the worktree is not to be trusted with a git command.
wt_admin() {
  local p=$1 line="" d admin back=""
  if [ ! -f "$p/.git" ] || [ -L "$p/.git" ]; then return 1; fi
  IFS= read -r line <"$p/.git" || [ -n "$line" ]
  case "$line" in
    "gitdir: "*) d=${line#gitdir: } ;;
    *) return 1 ;;
  esac
  case "$d" in /*) ;; *) d=$p/$d ;; esac
  admin=$(cd "$d" 2>/dev/null && pwd -P) || return 1
  [ "$(dirname "$admin")" = "$COMMON/worktrees" ] || return 1
  [ -f "$admin/gitdir" ] || return 1
  IFS= read -r back <"$admin/gitdir" || [ -n "$back" ]
  case "$back" in /*) ;; *) back=$admin/$back ;; esac
  [ "$(basename "$back")" = .git ] || return 1
  [ "$(cd "$(dirname "$back")" 2>/dev/null && pwd -P)" = "$(cd "$p" && pwd -P)" ] || return 1
  printf '%s\n' "$admin"
}

# wt_git <admin dir> <worktree> <git args...>: run git on a verified worktree through its admin directory, never
# through the .git file the worktree holds.
wt_git() {
  local admin=$1 dir=$2
  shift 2
  (cd "$dir" && git --git-dir="$admin" --work-tree="$dir" "$@")
}

# precious_ignored <admin dir> <worktree>: print the ignored files in it that are not regenerable, one per line.
# Fails when git status fails.
precious_ignored() {
  local admin=$1 dir=$2 entry f pat hit
  wt_git "$admin" "$dir" status --porcelain --ignored --untracked-files=normal --ignore-submodules=all -z >"$tmp/ignored" 2>/dev/null || return 1
  while IFS= read -r -d '' entry; do
    case "$entry" in
      '!! '*) f=${entry#'!! '} ;;
      *) continue ;;
    esac
    f=${f%/}
    [ -L "$dir/$f" ] && continue
    hit=0
    while IFS= read -r pat; do
      [ -n "$pat" ] || continue
      # the patterns are globs on purpose: an unquoted $pat in a case pattern is matched as one
      # shellcheck disable=SC2254
      case "$f" in $pat | */$pat) hit=1 ;; esac
    done <<EOF_PATTERNS
$REGEN_ALL
EOF_PATTERNS
    [ "$hit" = 1 ] || printf '%s\n' "$f"
  done <"$tmp/ignored"
}

# backup_reviews <admin dir> <worktree>: copy the worktree's untracked docs/reviews/*.md (not in subdirectories, not
# symlinks) to the main checkout's docs/reviews/, never over an existing file. A dry run prints the copy.
backup_reviews() {
  local admin=$1 dir=$2 f dest
  if [ -L "$ROOT/docs" ] || [ -L "$ROOT/docs/reviews" ]; then return 0; fi
  wt_git "$admin" "$dir" ls-files --others --exclude-standard -z -- docs/reviews >"$tmp/reviews" 2>/dev/null || {
    fail "git ls-files failed in $dir; its review reports were not checked"
    return 0
  }
  while IFS= read -r -d '' f; do
    case "$f" in
      docs/reviews/*/*) continue ;;
      docs/reviews/*.md) ;;
      *) continue ;;
    esac
    [ -f "$dir/$f" ] && [ ! -L "$dir/$f" ] || continue
    dest="$ROOT/$f"
    if [ -e "$dest" ] || [ -L "$dest" ]; then
      say "  review report $f already exists in the main checkout; not overwritten"
      continue
    fi
    [ "$APPLY" != 1 ] || mkdir -p "$ROOT/docs/reviews" || {
      fail "mkdir $ROOT/docs/reviews"
      continue
    }
    act cp -n "$dir/$f" "$dest"
    if [ "$APPLY" != 1 ] || [ -f "$dest" ]; then backed=$((backed + 1)); fi
  done <"$tmp/reviews"
}

# --- fetch ----------------------------------------------------------------------------------------------
say "== fetch (git fetch --prune origin runs even without --apply)"
git fetch --prune origin --quiet || {
  echo "cleanup.sh: git fetch failed; nothing was changed" >&2
  say "git fetch failed"
  exit 1
}
git rev-parse -q --verify "refs/remotes/origin/$BASE" >/dev/null || {
  echo "cleanup.sh: origin/$BASE does not exist; set base_branch in project.config.yml. Nothing was changed" >&2
  exit 1
}
BASE_REF="refs/remotes/origin/$BASE"
say "origin/$BASE = $(git rev-parse --short "$BASE_REF")"
COMMON=$(cd "$(git rev-parse --git-common-dir)" && pwd -P) || {
  echo "cleanup.sh: could not find the git directory; nothing was changed" >&2
  exit 1
}

# --- the worktree list ------------------------------------------------------------------------------------
tmp=$(mktemp -d "${TMPDIR:-/tmp}/roadmap-cleanup.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
CAN_REMOVE=1
GIT_MAJOR=0
GIT_MINOR=0
read -r GIT_MAJOR GIT_MINOR <<<"$(git version | sed -n 's/^git version \([0-9]*\)\.\([0-9]*\).*/\1 \2/p')"
if [ "${GIT_MAJOR:-0}" -lt 2 ] || { [ "${GIT_MAJOR:-0}" -eq 2 ] && [ "${GIT_MINOR:-0}" -lt 36 ]; }; then
  CAN_REMOVE=0
  say "git $GIT_MAJOR.$GIT_MINOR is older than 2.36: worktrees are listed but none is removed"
  git worktree list --porcelain | tr '\n' '\0' >"$tmp/list"
else
  git worktree list --porcelain -z >"$tmp/list"
fi || {
  echo "cleanup.sh: git worktree list failed; nothing was changed" >&2
  exit 1
}

# One record per worktree: path, branch ref (empty when detached), locked (0 or 1).
N=0
WT_PATH=()
WT_BRANCH=()
WT_LOCKED=()
cur_path=""
cur_branch=""
cur_locked=0
flush() {
  if [ -n "$cur_path" ]; then
    WT_PATH[N]=$cur_path
    WT_BRANCH[N]=$cur_branch
    WT_LOCKED[N]=$cur_locked
    N=$((N + 1))
  fi
  cur_path=""
  cur_branch=""
  cur_locked=0
}
while IFS= read -r -d '' field || [ -n "$field" ]; do
  case "$field" in
    "worktree "*) cur_path=${field#worktree } ;;
    "branch "*) cur_branch=${field#branch } ;;
    locked | "locked "*) cur_locked=1 ;;
    "") flush ;;
  esac
done <"$tmp/list"
flush
[ "$N" -gt 0 ] || {
  echo "cleanup.sh: git listed no worktrees; nothing was changed" >&2
  exit 1
}
ROOT=${WT_PATH[0]} # git lists the main worktree first

# --- worktrees --------------------------------------------------------------------------------------------
say ""
say "== worktrees (main checkout: $ROOT, never touched)"
removed=0
backed=0
would_branches="$tmp/would-remove-branches"
: >"$would_branches"
i=1
while [ "$i" -lt "$N" ]; do
  p=${WT_PATH[$i]}
  ref=${WT_BRANCH[$i]}
  locked=${WT_LOCKED[$i]}
  i=$((i + 1))
  if [ ! -d "$p" ]; then
    say "  $p: directory is missing; git worktree prune clears it"
    continue
  fi
  br=${ref#refs/heads/}
  kind=other
  case "$p" in "$ROOT"/.claude/worktrees/*) kind=claude ;; esac
  if ! admin=$(wt_admin "$p"); then
    say "  [$kind] $p branch=${br:-DETACHED} kept: its .git does not point into this repository's worktrees; no git command was run in it"
    continue
  fi
  status_failed=0
  dirty=0
  if dirty_out=$(wt_git "$admin" "$p" status --porcelain --untracked-files=normal --ignore-submodules=all 2>/dev/null); then
    dirty=$(printf '%s\n' "$dirty_out" | grep -c .)
  else
    status_failed=1
  fi
  active=$(find "$p" \( -name node_modules -o -name .git \) -prune -o -type f -mmin -120 -print 2>/dev/null | head -n 1)
  keep_all=$(precious_ignored "$admin" "$p") || status_failed=1
  keep=""
  [ -z "$keep_all" ] || keep=$(printf '%s\n' "$keep_all" | head -n 3 | tr '\n' ' ')
  merged=no
  [ -n "$ref" ] && git merge-base --is-ancestor "$ref" "$BASE_REF" 2>/dev/null && merged=yes
  why=""
  [ -n "$ref" ] || why="$why detached"
  [ "$merged" = yes ] || [ -z "$ref" ] || why="$why unmerged"
  [ "$dirty" = 0 ] || why="$why dirty($dirty)"
  if [ "$status_failed" = 1 ]; then
    why="$why status-failed(git status failed in it)"
    STATUS=1
  fi
  [ "$locked" = 0 ] || why="$why locked"
  [ -z "$active" ] || why="$why active(touched in the last 2 hours)"
  [ -z "$keep" ] || why="$why ignored-files-to-copy-out:${keep% }"
  say "  [$kind] $p branch=${br:-DETACHED} merged=$merged${why:+ kept:$why}"
  [ "$status_failed" = 1 ] || backup_reviews "$admin" "$p"
  if [ -z "$ref" ]; then
    say "    -> detached HEAD: if it has commits you want, run: git -C '$p' switch -c <name>"
  elif [ "$kind" != claude ]; then
    [ "$merged" = yes ] && [ "$dirty" = 0 ] && say "    -> merged and clean, outside .claude/worktrees: remove by hand if it is yours"
  elif [ -z "$why" ]; then
    if [ "$CAN_REMOVE" = 1 ]; then
      act git worktree remove "$p"
      removed=$((removed + 1))
      printf '%s\n' "$br" >>"$would_branches"
    fi
  fi
done
say "review reports backed up: $backed"
act git worktree prune

# --- local branches ---------------------------------------------------------------------------------------
say ""
say "== local branches (merged into origin/$BASE, not checked out anywhere)"
# What is checked out is read again: a worktree removed above no longer holds its branch.
checked_out=$(git worktree list --porcelain | sed -n 's|^branch refs/heads/||p')
if [ "$APPLY" != 1 ]; then
  # a dry run has removed nothing: leave out the branches of the worktrees it would remove, so it lists
  # every branch --apply deletes
  checked_out=$(printf '%s\n' "$checked_out" | grep -vxF -f "$would_branches")
fi
deleted=0
while IFS= read -r br; do
  [ -n "$br" ] || continue
  [ "$br" = "$BASE" ] && continue
  printf '%s\n' "$checked_out" | grep -qxF -- "$br" && continue
  if git merge-base --is-ancestor "refs/heads/$br" "$BASE_REF" 2>/dev/null; then
    act git branch -D -- "$br"
    deleted=$((deleted + 1))
  elif git rev-parse -q --verify "refs/remotes/origin/$br" >/dev/null; then
    say "  KEEP $br: not merged into origin/$BASE (on origin; squash-merged branches look like this)"
  else
    say "  KEEP $br: not merged into origin/$BASE and LOCAL ONLY ($(git rev-list --count "$BASE_REF..refs/heads/$br") commits not on origin/$BASE)"
  fi
done <<EOF_BRANCHES
$(git for-each-ref --format='%(refname:short)' refs/heads)
EOF_BRANCHES

say ""
if [ "$APPLY" = 1 ]; then
  say "Done: $removed worktrees removed, $deleted branches deleted."
else
  say "Dry run: $removed worktrees and $deleted branches listed as 'would'. Run again with --apply to do them."
fi
exit "$STATUS"
