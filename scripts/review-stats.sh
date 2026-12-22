#!/usr/bin/env bash
# Review log stats for the monthly pass (metrics extra; docs/rollout.md, Extras). scripts/doctor.sh
# runs this when it is at scripts/review-stats.sh. Counts saved reports in docs/reviews/: findings
# fixed, dismissed and unmarked, incomplete reports and unverified quotes. Cross-review reports (Codex,
# Antigravity, the headless Claude seat, both in one `-cross` report; plan reviews with their provider), delta
# re-checks (`-delta-r<n>`, no line of their own), owed records and stuck reports are counted on their own lines and
# never as Claude reviewer-agent reviews:
#   codex (30d): reports N fixed F dismissed X verdicts V[ block B (P%)]   (the same for antigravity)
#   cross-review owed (30d): N open M   (open: no later report of the same commit and kind: a plan-owed record closes on
#                                        a codex, antigravity or cross plan report, a high, diff or release one on a non-plan report)
# A report counts for the provider named in its file name; a `-cross` report counts per block (the
# `## Codex review:` / `## Antigravity review:` headings), and its `## Seat verdict` is nobody's. A block's
# verdict is its last `VERDICT:` line; reports saved before 1.9 have none. Prints counts only.
# Usage: scripts/review-stats.sh   Exit codes: always 0 (it only reports).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 0
shopt -s nullglob
reviews=()
cross=()
stuck=()
for f in docs/reviews/*-*.md; do
  case "$f" in
    *-codex.md | *-codex-plan.md | *-antigravity.md | *-antigravity-plan.md | *-claude.md | *-claude-plan.md | *-cross.md | *-cross-plan.md | *-owed.md | *-delta-r[0-9]*.md) cross+=("$f") ;;
    *-stuck.md) stuck+=("$f") ;;
    *) reviews+=("$f") ;;
  esac
done
if ((${#reviews[@]})); then
  recent=$(find docs/reviews -name '*-*.md' ! -name '*-codex.md' ! -name '*-codex-plan.md' ! -name '*-antigravity.md' ! -name '*-antigravity-plan.md' ! -name '*-claude.md' ! -name '*-claude-plan.md' ! -name '*-delta-r[0-9]*.md' ! -name '*-cross.md' ! -name '*-cross-plan.md' ! -name '*-owed.md' ! -name '*-stuck.md' -mtime -30 | wc -l | tr -d ' ')
  unmarked=$(cat "${reviews[@]}" | grep -cE '^- \[ \] \[[0-9]+\]')
  fixed=$(cat "${reviews[@]}" | grep -E '^- \[x\]' | grep -vc 'dismissed:')
  dismissed=$(cat "${reviews[@]}" | grep -c 'dismissed:')
  incomplete=$(cat "${reviews[@]}" | grep -c '^status: incomplete')
  unverified=$(cat "${reviews[@]}" | sed -n 's/^quotes: [0-9]* verified, \([0-9]*\) unverified.*/\1/p' | awk '{n += $1} END {print n + 0}')
  echo "reviews (30d): $recent  findings fixed: $fixed  dismissed: $dismissed  unmarked: $unmarked  incomplete: $incomplete  unverified quotes: $unverified"
  ((fixed + dismissed > 0)) && echo "agreement rate: $((100 * fixed / (fixed + dismissed)))%"
  cat "${reviews[@]}" | grep -oE 'dismissed: .*' | sort | uniq -c | awk '$1>=2 {$1=$1; print "  promote to false-positives? ", $0}'
fi
if ((${#cross[@]})) && command -v python3 >/dev/null; then
  python3 -I - <<'PY'
import os, re, time

DIR = "docs/reviews"
NOW = time.time()
VERDICT = re.compile(r"^VERDICT: (MERGE|NEEDS FIXES|BLOCK)\s*$")
OWED_DIFF = re.compile(r"^## Cross review owed: (high|diff|release|delta) \S+\.\.\S+ ")
BLOCK = re.compile(r"^## (Codex|Antigravity|Claude) (plan )?review:")
NAME = re.compile(r"^\d{4}-\d\d-\d\d-\d{6}-([0-9a-f]{4,64}|nogit)(?:-\d+)?-([a-z0-9-]+)\.md$")
PROVIDERS = ("codex", "antigravity", "claude")
seen = {p: False for p in PROVIDERS}
stat = {p: [0, 0, 0, 0, 0] for p in PROVIDERS}  # reports, fixed, dismissed, verdicts, blocks


def add(provider, lines, plan, recent):
    seen[provider] = True
    if not recent:
        return
    s = stat[provider]
    s[0] += 1
    for ln in lines:
        if ln.startswith("- [x]") and "dismissed:" not in ln:
            s[1] += 1
        if "dismissed:" in ln:
            s[2] += 1
    last = None if plan else next((VERDICT.match(ln).group(1) for ln in reversed(lines) if VERDICT.match(ln)), None)
    if last:
        s[3] += 1
        s[4] += last == "BLOCK"


names = sorted(n for n in os.listdir(DIR) if n.endswith(".md") and "-" in n) if os.path.isdir(DIR) else []
owed = []
closers = []
for n in names:
    path = os.path.join(DIR, n)
    try:
        recent = NOW - os.path.getmtime(path) < 30 * 86400
        lines = open(path, encoding="utf-8", errors="replace").read().split("\n")
    except OSError:
        continue
    plan = n.endswith("-plan.md")
    for p in PROVIDERS:
        if n.endswith("-%s.md" % p) or n.endswith("-%s-plan.md" % p):
            add(p, lines, plan, recent)
    if n.endswith(("-cross.md", "-cross-plan.md")):
        cur, seg = None, []
        for ln in lines + ["## Seat verdict"]:
            m = BLOCK.match(ln)
            if m or ln.startswith(("## Seat verdict", "## Cross ")):  # a provider's own ## headings stay in its block
                if cur:
                    add(cur, seg, plan, recent)
                cur, seg = (m.group(1).lower() if m else None), []
            elif cur:
                seg.append(ln)
    m = NAME.match(n)
    if m and n.endswith("-owed.md") and recent:
        # the kind is in the record's own header: a diff label is "<high|diff|release> <range>", a plan's is its file
        diff = bool(OWED_DIFF.match(lines[0])) if lines else False
        owed.append((n, m.group(1), diff))
    if m and (n.endswith(tuple("-%s%s.md" % (p, s) for p in PROVIDERS + ("cross",) for s in ("", "-plan"))) or "-delta-r" in n):
        closers.append((n, m.group(1), not plan))
for p in PROVIDERS:
    if seen[p]:
        r, f, d, v, b = stat[p]
        line = "%s (30d): reports %d fixed %d dismissed %d verdicts %d" % (p, r, f, d, v)
        if v:
            line += " block %d (%d%%)" % (b, 100 * b // v)
        print(line)
if any(n.endswith("-owed.md") for n in names):
    open_n = sum(1 for n, sha, diff in owed if not any(c > n and s == sha and d == diff for c, s, d in closers))
    print("cross-review owed (30d): %d open %d" % (len(owed), open_n))
PY
fi
if ((${#stuck[@]})); then
  echo "escalations (30d): $(find docs/reviews -name '*-stuck.md' -mtime -30 | wc -l | tr -d ' ')"
fi

exit 0
