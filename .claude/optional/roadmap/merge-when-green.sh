#!/usr/bin/env bash
# Merge one pull request only when every check on its exact head has succeeded.
# Usage: scripts/roadmap/merge-when-green.sh <pr> <sha-prefix> [--method merge|squash|rebase] [--timeout-min N] [--apply]
#   <pr>          the pull request number, in the repo named by project.config.yml
#   <sha-prefix>  the head commit you reviewed, at least its first 12 hex digits; any other head stops it
#   --method      how GitHub merges (default merge)
#   --timeout-min with --apply, how many minutes to wait for the checks, one poll a minute (default 120); the poll that
#                 confirms a green one may come after it
#   --apply       poll and merge; without it the checks are read once and nothing is merged
# A check run passes on SUCCESS, NEUTRAL or SKIPPED and a commit status on SUCCESS; every other result fails, and no
# checks at all is never green. Green is never read from one poll: the same set of checks, all passing (and GitHub's
# overall state SUCCESS when it gives one), must be seen on two polls in a row, a minute apart. A check registered
# later than that can still be missed: make the checks that matter required in branch protection. The merge names the
# head that was polled, so GitHub refuses it if the head moved since.
# Needs python3 3.8 or later and gh, signed in with permission to merge.
# Environment: ROADMAP_GH_TIMEOUT, seconds to wait for one gh call (default 60); ROADMAP_WAIT_SCALE, a multiplier for
# every sleep, the minute between polls included (default 1; the tests use 0).
# Exit codes: 0 merged, or the pull request is no longer open or was closed without merging (dry run: it would merge,
# or would wait for the checks); 1 a check failed, the head moved, it timed out, or GitHub failed (dry run: a check
# failed or the head differs); 2 usage or invalid project.config.yml, or run from the dormant
# .claude/optional/roadmap directory.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) || exit 1
case "$here" in
  */.claude/optional/roadmap)
    echo "merge-when-green.sh: the roadmap module is off; run scripts/extras.sh on roadmap first" >&2
    exit 2
    ;;
esac
cd "$here/../.." || exit 1

command -v python3 >/dev/null || {
  echo "merge-when-green.sh: python3 is required" >&2
  exit 1
}
python3 -I -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' || {
  echo "merge-when-green.sh: python3 3.8 or later is required" >&2
  exit 1
}
exec python3 -I "$here/roadmap.py" merge-when-green "$@"
