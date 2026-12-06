#!/usr/bin/env bash
# Plan work from GitHub issues: a project board, labels and milestones for a new repo, or a backlog document adopted into issues.
# Usage: scripts/roadmap/roadmap.sh <init | check [--offline] | get <key> | bootstrap [--apply] | adopt extract <doc>... | adopt import [--apply] | adopt freeze <doc> [--apply]>
#   init       copy the seeds: project.config.yml at the repo root, ROADMAP.md and RULES.md under docs/ (never overwrites)
#   check      validate project.config.yml; without --offline also compare it with GitHub (read only; exit 3 when work remains)
#   get        print one config value (a dotted key such as board.owner), for scripts
#   bootstrap  create the labels, milestones and board the config names; a dry run unless --apply
#   adopt      extract a backlog document into a plan, import it as issues, then freeze the document
# Every GitHub write is a dry run unless --apply is given.
# Needs python3 3.8 or later; gh for every command but init, get, check --offline, adopt extract and adopt freeze; claude only for adopt extract.
# Environment: ROADMAP_GH_TIMEOUT, seconds to wait for one gh call (default 60); ROADMAP_WAIT_SCALE, a multiplier
# for every retry sleep (default 1; the tests use 0).
# Exit codes: 0 done; 1 failed (GitHub error, refused, lock held, missing tool); 2 usage, invalid config, or run from the
# dormant .claude/optional/roadmap directory;
# 3 finished but manual steps remain (bootstrap and check only).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) || exit 1
case "$here" in
  */.claude/optional/roadmap)
    echo "roadmap.sh: the roadmap module is off; run scripts/extras.sh on roadmap first" >&2
    exit 2
    ;;
esac
cd "$here/../.." || exit 1

usage() {
  sed -n '3p' "$0" | sed 's/^# //' >&2
  exit 2
}

case "${1:-}" in
  init | check | get | bootstrap | adopt)
    command -v python3 >/dev/null || {
      echo "roadmap.sh: python3 is required" >&2
      exit 1
    }
    python3 -I -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' || {
      echo "roadmap.sh: python3 3.8 or later is required" >&2
      exit 1
    }
    exec python3 -I "$here/roadmap.py" "$@"
    ;;
  *) usage ;;
esac
