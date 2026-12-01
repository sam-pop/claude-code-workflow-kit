#!/usr/bin/env bash
# Save agent reports to docs/reviews/, named by kind.
#   stop      SubagentStop hook (matcher: reviewer|security-auditor|codex-reviewer|writer);
#             report is in last_assistant_message
#   handback  PostToolUse hook on SubagentHandback; report is in tool_input.message
# Saved by the first line: "## Review:" -> review, "## Security audit:" -> security,
# "## Codex review:" -> codex, "## Codex plan review:" -> codex-plan (never verified: no code to
# check quotes against), "## STUCK:" -> stuck (a writer that hit a stop rule). Anything else
# is ignored, so a normal writer report or a handback from any other agent is never saved.
# When the verify-review extra is on (scripts/verify-review.sh exists), review and codex reports are
# then checked by it, and its `### Verification`
# block is appended to the saved file; when it finds issues (an incomplete report, a quote not in
# the code, a changed file not in ### Coverage) the hook prints a systemMessage with its summary
# (counts only: file names stay in the report). When verify-review times out (20 s) or fails, the
# block says "not run (timeout|error)" and the hook says so too.
# Where it goes: docs/reviews/ of the worktree that has the reviewed branch checked out. The first line may
# end `— branch <branch> — commit <sha>` (a reviewer, a stuck writer) or `— commit <sha>` (security,
# codex). A branch checked out in exactly one live worktree names that worktree; otherwise, with no
# branch, the one worktree whose HEAD is that commit; otherwise the lead's checkout (CLAUDE_PROJECT_DIR),
# as with no such token. A branch rule never yields to the commit. Header values are untrusted: a branch
# is only compared with `git worktree list`, a commit must be hex and resolve in git, and the directory
# comes only from git's output. A worktree whose directory is gone is skipped, never re-created.
# <sha> in the file name is the header's commit when git resolves it, else the HEAD of the worktree
# chosen. verify-review runs from that worktree (its base diff) only when its scripts/verify-review.sh
# is byte-identical to the lead checkout's copy, and then the lead's bytes are run; a copy that differs
# is never run: the block says "not run (differs)" and the hook says so. The lead's checkout is trusted
# as it is (with the reviewed branch checked out there, its own copy runs, as before).
# Another worktree is untrusted (an agent writes there, and this hook runs outside agent permissions):
# git runs with GIT_DIR set to its admin dir in the lead repository, never through the worktree's own
# .git file; a worktree with no admin dir there falls back to the lead. The report is created through
# directory descriptors that follow no symlink; if docs/reviews cannot be made or opened there, the
# report is saved in the lead and the message says "could not save in <worktree>". verify-review reads
# a private copy of the report; PATH keeps only absolute entries. Needs git 2.36 (worktree list -z),
# else every report goes to the lead.
# When the report is not in the lead's checkout, the hook prints one systemMessage with its absolute path
# (printable ASCII only, other characters shown as ?, at most 300 characters). Only a `— branch` or
# `— commit` token is read.
# Files: docs/reviews/<date>-<time>-<sha>-<kind>.md; a second report in the same second gets -2, -3, …
# before the kind, and an existing file is never overwritten.
# Usage: capture-review.sh <stop|handback> with the hook JSON on stdin; CLAUDE_PROJECT_DIR is the repo.
# Always exits 0: capture never blocks the work.
cd "${CLAUDE_PROJECT_DIR:-$(dirname "$0")/..}" || exit 0
command -v python3 >/dev/null || exit 0
MODE="${1:-stop}" python3 -I -c '
import json, os, re, shutil, stat, sys, datetime, subprocess, tempfile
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
elif t.startswith("## STUCK:"):
    kind = "stuck"
else:
    sys.exit(0)
lead = os.path.realpath(".")
# Every subprocess runs from a directory an agent may control: drop empty and relative PATH entries.
os.environ["PATH"] = os.pathsep.join(d for d in os.environ.get("PATH", "").split(os.pathsep) if os.path.isabs(d))
def read_bytes(f):  # a regular file under 1 MiB, else None: never block on a FIFO or read a device forever
    try:
        fd = os.open(f, os.O_RDONLY | os.O_NONBLOCK)
    except OSError:
        return None
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            return None
        data = os.read(fd, 1 << 20)
        return data if len(data) < 1 << 20 else None
    except OSError:
        return None
    finally:
        os.close(fd)
trusted_verify = read_bytes("scripts/verify-review.sh")  # the lead copy decides whether verify-review is on
first = t.split("\n", 1)[0]
def last(p):
    m = re.findall(p, first)
    return m[-1] if m else None
b = last(r"\u2014\s*branch\s+([A-Za-z0-9._/-]{1,200})(?=\s|$)")
c = last(r"\u2014\s*commit\s+([0-9a-fA-F]{7,40})(?=\s|$)")
def git(*a, env=None, cwd=None):
    try:
        r = subprocess.run(["git"] + list(a), capture_output=True, text=True, timeout=2, env=env, cwd=cwd)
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
genv = None
if target != lead:
    # Git in another worktree uses its admin dir in the lead repository, never the .git file the worktree
    # holds: that file and anything it points at are the agent to write (core.fsmonitor and the like).
    common = git("rev-parse", "--path-format=absolute", "--git-common-dir")
    admin = None
    try:
        for name in sorted(os.listdir(os.path.join(common, "worktrees"))):
            d = os.path.join(common, "worktrees", name)
            with open(os.path.join(d, "gitdir"), encoding="utf-8", errors="replace") as f:
                if os.path.realpath(os.path.dirname(f.read().strip())) == target:
                    admin = d
                    break
    except OSError:
        pass
    if admin:
        genv = dict(os.environ, GIT_DIR=admin, GIT_WORK_TREE=target)
    else:
        target = lead
sha = (git("rev-parse", "--short", full) if full else "") or git("rev-parse", "--short", "HEAD", env=genv, cwd=target)
if not re.fullmatch(r"[0-9a-f]{4,40}", sha):
    sha = "nogit"
NOFOLLOW_DIR = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
def save(root):  # create docs/reviews/<name> under root through directory fds: no symlink is ever followed
    fds = [os.open(root, os.O_RDONLY | os.O_DIRECTORY)]
    try:
        for part in ("docs", "reviews"):
            try:
                os.mkdir(part, dir_fd=fds[-1])
            except FileExistsError:
                pass
            fds.append(os.open(part, NOFOLLOW_DIR, dir_fd=fds[-1]))
        stem = "%s-%s" % (datetime.datetime.now().strftime("%Y-%m-%d-%H%M%S"), sha)
        for n in range(1, 100):
            name = "%s%s-%s.md" % (stem, "" if n == 1 else "-%d" % n, kind)
            try:
                return os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644, dir_fd=fds[-1]), \
                    "docs/reviews/" + name
            except FileExistsError:
                continue
        return None, None
    finally:
        for d in fds:
            os.close(d)
note = ""
try:
    out, path = save(target)
except OSError:
    out, path = None, None
if out is None and target != lead:
    note = "could not save in %s; " % target
    target, genv = lead, None
    try:
        out, path = save(lead)
    except OSError:
        sys.exit(0)
if out is None:
    sys.exit(0)
os.write(out, (t.rstrip() + "\n").encode("utf-8"))

def safe(line):  # printable ASCII only: the message reaches the session with more authority than a file
    return re.sub(r"[^ -~]", "?", line)[:300]

shown = path if target == lead else safe(os.path.join(target, path))
msg = "" if target == lead and not note else "%sReport saved to %s" % (safe(note), shown)
if kind in ("review", "codex") and trusted_verify is not None:
    why = None
    # A hook runs outside agent permissions: in another worktree, run only the bytes of the lead checkout, and
    # only when the copy in that worktree matches them (bash -c runs the bytes compared; argument zero keeps the path).
    if target != lead and read_bytes(os.path.join(target, "scripts/verify-review.sh")) != trusted_verify:
        why = "differs"
    else:
        tmp = tempfile.mkdtemp()  # verify-review reads a private copy: the saved file may be swapped under it
        try:
            copy = os.path.join(tmp, os.path.basename(path))
            with open(copy, "w", encoding="utf-8") as f:
                f.write(t.rstrip() + "\n")
            cmd = ["bash", "scripts/verify-review.sh", copy] if target == lead else \
                ["bash", "-c", trusted_verify.decode("utf-8", "replace"), "scripts/verify-review.sh", copy]
            r = subprocess.run(cmd, capture_output=True, text=True, errors="replace", timeout=20, env=genv, cwd=target)
            if r.returncode not in (0, 1) or not r.stdout.strip():
                why = "error"
        except subprocess.TimeoutExpired:
            why = "timeout"
        except Exception:
            why = "error"
        finally:
            shutil.rmtree(tmp, ignore_errors=True)
    if why:
        os.write(out, ("\n### Verification\n\nnot run (%s)\n" % why).encode("utf-8"))
        msg = "%sReview saved to %s: verification not run (%s); check the report by hand" % (safe(note), shown, why)
    else:
        os.write(out, (r.stdout.rstrip() + "\n").encode("utf-8"))
        if r.returncode == 1:
            keep = [l for l in r.stdout.split("\n") if l.startswith(("status:", "quotes:", "coverage:"))]
            keep = [safe(re.sub(r"(not in ### Coverage): .*", r"\1 (named in the report)", l)) for l in keep]
            msg = "%sReview saved to %s: %s" % (safe(note), shown, "; ".join(keep))
os.close(out)
if msg:
    print(json.dumps({"systemMessage": msg}))
'
exit 0
