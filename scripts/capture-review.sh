#!/usr/bin/env bash
# Save agent reports to docs/reviews/, named by kind.
#   stop      SubagentStop hook (matcher: reviewer|security-auditor|codex-reviewer|cross-reviewer|writer);
#             report is in last_assistant_message
#   handback  PostToolUse hook on SubagentHandback; report is in tool_input.message
# Saved by the first line: "## Review:" -> review, "## Security audit:" -> security,
# "## Codex review:" -> codex, "## Codex plan review:" -> codex-plan, "## Antigravity review:" ->
# antigravity, "## Antigravity plan review:" -> antigravity-plan, "## Claude review:" -> claude and "## Claude plan
# review:" -> claude-plan (the headless Claude seat), "## Cross review:" -> cross (both
# providers in one report), "## Cross plan review:" -> cross-plan, "## Cross review owed:" -> owed (no
# provider could review; filed under the commit it names; the plan kinds and owed are never verified: no
# code to check quotes against), "## <Codex|Antigravity|Claude|Cross> delta review:" -> delta (a re-check of fix
# commits, never verified: its lines answer earlier findings), "## STUCK:" -> stuck (a writer that hit a stop rule). Anything else
# is ignored, so a normal writer report or a handback from any other agent is never saved.
# When the verify-review extra is on (scripts/verify-review.sh exists), review, codex, antigravity and
# cross reports are then checked by it, and its `### Verification`
# block is appended to the saved file; when it finds issues (an incomplete report, a quote not in
# the code, a changed file not in ### Coverage) the hook prints a systemMessage with its summary
# (counts only: file names stay in the report). When verify-review times out (20 s) or fails, the
# block says "not run (timeout|error)" and the hook says so too.
# Where it goes: docs/reviews/ of the worktree that has the reviewed branch checked out. The first line may
# end `— branch <branch> — commit <sha>` (a reviewer, a stuck writer) or `— commit <sha>` (security,
# a cross-review report or owed record). A branch checked out in exactly one live worktree names that worktree; otherwise, with no
# branch, the one worktree whose HEAD is that commit; otherwise the lead's checkout (CLAUDE_PROJECT_DIR),
# as with no such token. A branch rule never yields to the commit. Header values are untrusted: a branch
# is only compared with `git worktree list`, a commit must be hex and resolve in git, and the directory
# comes only from git's output. A worktree whose directory is gone is skipped, never re-created.
# <sha> in the file name is the header's commit when git resolves it, else the HEAD of the worktree
# chosen. Another worktree is untrusted (an agent writes there, and this hook runs outside agent
# permissions): the hook runs no git, script or PATH lookup there, only creates the report through
# directory descriptors that follow no symlink. If docs/reviews cannot be made or opened there, the
# report is saved in the lead and the message says "could not save in <worktree>". verify-review runs
# only in the lead's checkout (trusted as it is, directory symlinks included); a report saved in another
# worktree gets "not run (other worktree)", and the message says to check the report by hand.
# PATH keeps only absolute entries. Needs git 2.36 (worktree list -z), else every report goes to the lead.
# When the report is not in the lead's checkout, the hook prints one systemMessage with its absolute path
# (printable ASCII only, other characters shown as ?, at most 300 characters). Only the tokens ending
# the first line are read; <sha> is 4 to 64 hex digits.
# Files: docs/reviews/<date>-<time>-<sha>-<kind>.md; a second report in the same second gets -2, -3, …
# before the kind, and an existing file is never overwritten. A delta carries its round instead:
# <date>-<time>-<sha>-delta-r<n>.md, n one more than the delta reports of that commit already there.
# Usage: capture-review.sh <stop|handback> with the hook JSON on stdin; CLAUDE_PROJECT_DIR is the repo.
# Always exits 0: capture never blocks the work.
cd "${CLAUDE_PROJECT_DIR:-$(dirname "$0")/..}" || exit 0
command -v python3 >/dev/null || exit 0
MODE="${1:-stop}" python3 -I -c '
import json, os, re, sys, datetime, subprocess
try:
    h = json.load(sys.stdin)
except Exception:
    sys.exit(0)
if os.environ["MODE"] == "handback":
    text = (h.get("tool_input") or {}).get("message") or ""
else:
    text = h.get("last_assistant_message") or ""
t = text.lstrip()
if t.startswith("## Review:"):
    kind = "review"
elif t.startswith("## Security audit:"):
    kind = "security"
elif t.startswith("## Codex review:"):
    kind = "codex"
elif t.startswith("## Codex plan review:"):
    kind = "codex-plan"
elif t.startswith("## Antigravity review:"):
    kind = "antigravity"
elif t.startswith("## Antigravity plan review:"):
    kind = "antigravity-plan"
elif t.startswith("## Claude review:"):
    kind = "claude"
elif t.startswith("## Claude plan review:"):
    kind = "claude-plan"
elif t.startswith("## Cross review owed:"):
    kind = "owed"
elif t.startswith("## Cross review:"):
    kind = "cross"
elif t.startswith("## Cross plan review:"):
    kind = "cross-plan"
elif re.match(r"## (Codex|Antigravity|Claude|Cross) delta review:", t):
    kind = "delta"
elif t.startswith("## STUCK:"):
    kind = "stuck"
else:
    sys.exit(0)
lead = os.path.realpath(".")
# Subprocesses run only in the lead; PATH still keeps only absolute entries, so none is ever resolved
# against a working directory.
os.environ["PATH"] = os.pathsep.join(d for d in os.environ.get("PATH", "").split(os.pathsep) if os.path.isabs(d))
first = t.split("\n", 1)[0]
# Only the suffix ending the line counts: title text supplies a token only when it ends the line, and a
# branch only in a review or STUCK report (the security and Codex headers never carry one). The branch is
# only compared with the worktree list, never passed to git or a path, so any name git allows is accepted.
m = kind in ("review", "stuck") and \
    re.search(r"\u2014[ \t]*branch[ \t]+([^ \t\r\n]+)[ \t]+\u2014[ \t]*commit[ \t]+([0-9a-fA-F]{4,64})\s*$", first) or \
    re.search(r"()\u2014\s*commit\s+([0-9a-fA-F]{4,64})\s*$", first)
b, c = m.groups() if m else ("", "")
def git(*a):
    try:
        r = subprocess.run(["git"] + list(a), capture_output=True, text=True, timeout=2)
        return r.stdout.strip() if r.returncode == 0 else ""
    except Exception:
        return ""
full = git("rev-parse", "--verify", "--quiet", c + "^{commit}") if c else ""
wts, cur = [], {}
for field in git("worktree", "list", "--porcelain", "-z").split("\0") + [""]:
    if field:
        k, _, v = field.partition(" ")
        cur[k] = v
        continue
    if cur.get("worktree") and "prunable" not in cur and os.path.isdir(cur["worktree"]):
        wts.append(cur)
    cur = {}
if b:
    hit = [w for w in wts if w.get("branch") == "refs/heads/" + b]
else:
    hit = [w for w in wts if full and w.get("HEAD") == full]
target = os.path.realpath(hit[0]["worktree"]) if len(hit) == 1 else lead
# Another worktree is untrusted (an agent writes there; this hook runs outside agent permissions): no git,
# script or path lookup ever runs there. Its HEAD comes from the lead repository, and the report is only
# written, through directory descriptors that follow no symlink. The lead checkout is trusted as it is.
head = hit[0].get("HEAD", "") if target != lead else "HEAD"
sha = (git("rev-parse", "--short", full) if full else "") or \
    (git("rev-parse", "--short", head) if re.fullmatch(r"[0-9a-f]{40,64}|HEAD", head) else "")
if not re.fullmatch(r"[0-9a-f]{4,64}", sha):
    sha = "nogit"
def save(root, follow):  # returns (fd, "docs/reviews/<name>") for a new file, or (None, None)
    # follow: the lead, trusted as it is, by path as before. Otherwise only through directory fds that
    # follow no symlink; a python without dir_fd support raises, and the caller falls back to the lead.
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW
    stem = "%s-%s" % (datetime.datetime.now().strftime("%Y-%m-%d-%H%M%S"), sha)
    names = ["%s%s-%s.md" % (stem, "" if n == 1 else "-%d" % n, kind) for n in range(1, 100)]
    def rounds(listing):  # delta names: the next round of this commit, upwards; earlier rounds are never reused
        done = [int(m.group(1)) for m in (re.search(r"-%s-delta-r([0-9]+)\.md$" % re.escape(sha), x) for x in listing) if m]
        start = max(done, default=0) + 1
        return ["%s-delta-r%d.md" % (stem, n) for n in range(start, start + 99)]
    if follow:
        os.makedirs(os.path.join(root, "docs", "reviews"), exist_ok=True)
        if kind == "delta":
            names = rounds(os.listdir(os.path.join(root, "docs", "reviews")))
        for name in names:
            try:
                return os.open(os.path.join(root, "docs", "reviews", name), flags, 0o666), "docs/reviews/" + name
            except FileExistsError:
                continue
        return None, None
    if not (os.open in os.supports_dir_fd and os.mkdir in os.supports_dir_fd and hasattr(os, "O_DIRECTORY")):
        raise OSError("no dir_fd support")
    fds = [os.open(root, os.O_RDONLY | os.O_DIRECTORY)]
    try:
        for part in ("docs", "reviews"):
            try:
                os.mkdir(part, dir_fd=fds[-1])
            except FileExistsError:
                pass
            fds.append(os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fds[-1]))
        if kind == "delta":
            names = rounds(os.listdir(fds[-1]))
        for name in names:
            try:
                return os.open(name, flags, 0o666, dir_fd=fds[-1]), "docs/reviews/" + name
            except FileExistsError:
                continue
        return None, None
    finally:
        for d in fds:
            os.close(d)

def safe(line):  # printable ASCII only: the message reaches the session with more authority than a file
    return re.sub(r"[^ -~]", "?", line)[:300]

# Encoded before any file exists: a lone surrogate in the JSON is written as a visible escape.
data = (t.rstrip() + "\n").encode("utf-8", "backslashreplace")
note = ""
out = None
if target != lead:
    try:
        out, path = save(target, False)
    except Exception:
        out = None
    if out is None:
        note = "could not save in %s; " % safe(target)
        target = lead
if out is None:
    try:
        out, path = save(lead, True)
    except Exception:
        out = None
    if out is None:
        print(json.dumps({"systemMessage": "%sreport not saved: docs/reviews could not be written" % note}))
        sys.exit(0)
os.write(out, data)
shown = path if target == lead else safe(os.path.join(target, path))
msg = "" if target == lead and not note else "%sReport saved to %s" % (note, shown)
if kind in ("review", "codex", "antigravity", "claude", "cross") and os.path.isfile("scripts/verify-review.sh"):
    why = None
    if target != lead:
        why = "other worktree"
    else:
        try:
            r = subprocess.run(["bash", "scripts/verify-review.sh", path], capture_output=True, text=True,
                               errors="replace", timeout=20)
            if r.returncode not in (0, 1) or not r.stdout.strip():
                why = "error"
        except subprocess.TimeoutExpired:
            why = "timeout"
        except Exception:
            why = "error"
    if why:
        os.write(out, ("\n### Verification\n\nnot run (%s)\n" % why).encode("utf-8"))
        if why == "other worktree":
            msg += "; verification not run (other worktree); check the report by hand"
        else:
            msg = "%sReview saved to %s: verification not run (%s); check the report by hand" % (note, shown, why)
    else:
        os.write(out, (r.stdout.rstrip() + "\n").encode("utf-8"))
        if r.returncode == 1:
            keep = [l for l in r.stdout.split("\n") if l.startswith(("status:", "quotes:", "coverage:"))]
            keep = [safe(re.sub(r"(not in ### Coverage): .*", r"\1 (named in the report)", l)) for l in keep]
            msg = "%sReview saved to %s: %s" % (note, shown, "; ".join(keep))
os.close(out)
if msg:
    print(json.dumps({"systemMessage": msg}))
'
exit 0
