#!/usr/bin/env bash
# UserPromptSubmit hook: keep sessions to one issue (docs/RULES.md, "Session flow", with the roadmap extra on).
# Prints one line of context for Claude when
#   - the issue in the branch name (<type>/<n>-<slug>) is CLOSED on GitHub, or
#   - the session transcript is older than SESSION_MAX_HOURS (default 12).
# Silent otherwise, and always exits 0. It does nothing while the roadmap extra is off (no scripts/roadmap/).
# git gets SESSION_DRIFT_GIT_TIMEOUT_S (default 2) and gh SESSION_DRIFT_GH_TIMEOUT_S (default 4), each clamped to
# 0.1-5 s (a non-number, nan included, skips that step silently), so at the defaults the hook ends well inside
# the 10 s timeout in .claude/settings.json, where Claude Code cancels it. The overrides exist for tests. gh's
# answer, a failure included, is cached for 10 min in $TMPDIR per repository and issue, so most prompts cost a
# file stat. The age check needs a file birth time (macOS); elsewhere it is skipped.
unset CDPATH
cd "${CLAUDE_PROJECT_DIR:-$(dirname "$0")/..}" 2>/dev/null || exit 0
[ -d scripts/roadmap ] || exit 0
command -v python3 >/dev/null || exit 0
python3 -I -c '
import hashlib, json, os, re, stat, subprocess, sys, tempfile, time


def secs(name, default):
    return min(max(float(os.environ.get(name, default)), 0.1), 5)


start = time.time()
try:
    hook = json.load(sys.stdin)
    if not isinstance(hook, dict):
        raise ValueError
except Exception:
    sys.exit(0)  # not the hook JSON: say nothing
out = []

try:
    top, branch = subprocess.run(["git", "rev-parse", "--show-toplevel", "--abbrev-ref", "HEAD"],
                                 capture_output=True, text=True, check=True,
                                 timeout=secs("SESSION_DRIFT_GIT_TIMEOUT_S", "2")).stdout.split("\n")[:2]
except Exception:
    top, branch = "", ""
m = re.match(r"^[a-z]+/(\d+)-", branch)
if m:
    n = m.group(1)
    key = hashlib.sha256(top.encode()).hexdigest()[:12]
    cache = os.path.join(tempfile.gettempdir(), f"kit-issue-state-{key}-{n}")
    state = ""
    try:
        st = os.lstat(cache)  # trust a regular file of ours only: no link, no other owner
        if stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid() and time.time() - st.st_mtime < 600:
            state = open(cache).read().strip()
    except OSError:
        pass
    if not state:
        state = "UNKNOWN"
        try:
            r = subprocess.run(["gh", "issue", "view", n, "--json", "state", "-q", ".state"],
                               capture_output=True, text=True,
                               timeout=max(0.1, min(secs("SESSION_DRIFT_GH_TIMEOUT_S", "4"), 8.5 - (time.time() - start))))
            if r.returncode == 0 and r.stdout.strip():
                state = r.stdout.strip()
        except Exception:
            pass
        try:
            tmp = f"{cache}.{os.getpid()}"
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
            with os.fdopen(fd, "w") as f:
                f.write(state)
            os.replace(tmp, cache)
        except OSError:
            pass
    if state == "CLOSED":
        out.append(f"🏁 #{n} (the issue in this branch name) is CLOSED on GitHub. If its scope is done, "
                   "lead your reply with the 🏁 line and suggest \"wrap up\"; new work starts in a "
                   "new session (docs/RULES.md, Session flow).")

try:
    limit = float(os.environ.get("SESSION_MAX_HOURS", "12"))
    born = os.stat(hook.get("transcript_path") or "").st_birthtime
    hours = (time.time() - born) / 3600
    if hours > limit:
        out.append(f"⏱ This session is {hours:.0f} h old (limit {limit:g} h). Suggest wrapping up "
                   "at the next stop point; new work starts in a new session.")
except Exception:
    pass

if out:
    print("\n".join(out))
' 2>/dev/null
exit 0
