#!/usr/bin/env bash
# List the Prod check of every pull request a release ships (docs/RULES.md, "Prod checks ride the release").
# Usage: scripts/roadmap/release-prod-checks.sh <last fully verified release commit> [<head>]
# Walks the first-parent commits in <base>..<head> (default HEAD) and asks GitHub which merged pull request
# into the base branch each one came from, so merge, squash and rebase merges all count, whatever the commit
# subject says. The base branch is $BASE_BRANCH, else base_branch in project.config.yml. Prints each pull
# request's number, title and Prod check line.
# The entry is the body's first non-blank line, `Prod check: <steps>` or `Prod check: none — <why>`
# (em dash, a reason with a letter or digit, no `<...>` placeholder left), and the text `Prod check:` appears
# nowhere else in the body. Anything else is MISSING or INVALID.
# Exit 0: <base> is on <head>'s first-parent chain, every commit maps to a merged pull request and every
#         pull request has exactly one valid entry.
# Exit 1: anything else (BAD RANGE, UNMAPPED commit, FAIL gh/git call, MISSING or INVALID entry). The release stops.
# Exit 2: usage, or run from the dormant .claude/optional/roadmap directory.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) || exit 1
case "$here" in
  */.claude/optional/roadmap)
    echo "release-prod-checks.sh: the roadmap module is off; run scripts/extras.sh on roadmap first" >&2
    exit 2
    ;;
esac
[ $# -ge 1 ] || {
  echo "usage: $0 <last fully verified release commit> [<head>]" >&2
  exit 2
}
cd "$here/../.." || exit 1
command -v python3 >/dev/null || {
  echo "FAIL python3 not found" >&2
  exit 1
}
branch=${BASE_BRANCH:-}
if [ -z "$branch" ]; then
  branch=$(python3 -I "$here/roadmap.py" get base_branch 2>/dev/null) || branch=""
fi
[ -n "$branch" ] || {
  echo "FAIL base branch: set BASE_BRANCH or base_branch in project.config.yml"
  exit 1
}
exec python3 -I - "$branch" "$@" <<'PY'
import json, re, subprocess, sys

branch = sys.argv[1]
base = sys.argv[2]
head = sys.argv[3] if len(sys.argv) > 3 else "HEAD"
bad = 0


def run(*args):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=60)
    except Exception as e:
        return subprocess.CompletedProcess(args, 1, "", str(e))


def gh_json(*args):
    r = run("gh", *args)
    if r.returncode != 0:
        return None
    try:
        return json.loads(r.stdout)
    except ValueError:
        return None


def clean(text):
    """The text as printed: control and other non-printable characters (an escape sequence, a line break, U+2028) become spaces."""
    return "".join(c if c.isprintable() else " " for c in str(text))


def commit(ref):
    r = run("git", "rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}")
    return r.stdout.strip() if r.returncode == 0 else ""


b, h = commit(base), commit(head)
if not b or not h:
    print(f"BAD RANGE {base}..{head}: not a commit")
    sys.exit(1)
chain = run("git", "rev-list", "--first-parent", h)
if chain.returncode != 0 or b not in chain.stdout.split():
    print(f"BAD RANGE {base}..{head}: {base} is not on {head}'s first-parent chain")
    sys.exit(1)

r = run("git", "rev-list", "--first-parent", "--reverse", f"{b}..{h}")
if r.returncode != 0:
    print(f"FAIL git rev-list {base}..{head}: {r.stderr.strip()}")
    sys.exit(1)
commits = r.stdout.split()

r = run("gh", "repo", "view", "--json", "nameWithOwner", "-q", ".nameWithOwner")
repo = r.stdout.strip() if r.returncode == 0 else ""
if not repo:
    print("FAIL gh repo view")
    sys.exit(1)

prs = []
for c in commits:
    pulls = gh_json("api", f"repos/{repo}/commits/{c}/pulls")
    if not isinstance(pulls, list):
        print(f"FAIL     {c[:8]} gh api commits/pulls")
        bad = 1
        continue
    nums = [p.get("number") for p in pulls
            if p.get("merged_at") and (p.get("base") or {}).get("ref") == branch]
    if not nums:
        subject = run("git", "show", "-s", "--format=%s", c).stdout.strip()
        print(f"UNMAPPED {c[:8]} {clean(subject)}")
        bad = 1
    for n in nums:
        if n not in prs:
            prs.append(n)

for n in prs:
    pr = gh_json("pr", "view", str(n), "--json", "title,body")
    if not isinstance(pr, dict):
        print(f"FAIL     #{n} gh pr view")
        bad = 1
        continue
    print(f"#{n} {clean(pr.get('title', ''))}")
    # No Markdown parsing. The entry is the body's first non-blank physical line (CR/LF breaks
    # only), and the text `Prod check:` occurs nowhere else, so neither an example nor a
    # forgotten entry can pass for the author's check.
    body = pr.get("body") or ""
    first = next((l for l in re.split(r"\r\n|\r|\n", body) if l.strip()), "")
    count = body.count("Prod check:")
    entry = first[len("Prod check:"):].strip()
    reason = re.fullmatch(r"(?i)none — (.+)", entry)
    if count == 0:
        print("   MISSING Prod check line")
        bad = 1
    elif count > 1:
        print(f"   INVALID `Prod check:` appears {count} times; keep exactly one")
        bad = 1
    elif not first.startswith("Prod check:"):
        print("   INVALID `Prod check:` must be the first line of the PR body")
        bad = 1
    elif re.search(r"<[^<>]*>", entry):
        print(f"   INVALID Prod check: {clean(entry)}; replace the <...> placeholder with steps or `none — <why>`")
        bad = 1
    elif not entry or (re.match(r"(?i)none\b", entry)
                       and not (reason and any(c.isalpha() or c.isdigit() for c in reason.group(1)))):
        print(f"   INVALID Prod check: {clean(entry) or '(empty)'}; give steps or `none — <why>`")
        bad = 1
    else:
        print(f"   Prod check: {clean(entry)}")

sys.exit(bad)
PY
