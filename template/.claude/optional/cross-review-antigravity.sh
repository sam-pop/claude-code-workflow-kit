#!/usr/bin/env bash
# The Antigravity provider of the cross-review seat (the antigravity extra): Google's agy CLI, a Gemini
# review. Sourced by scripts/cross-review.sh, never run on its own: on, this file is
# scripts/cross-review-antigravity.sh; off, it waits in .claude/optional/. `scripts/extras.sh on antigravity`
# moves it. The seat checks it against the base branch before it runs (docs/rollout.md, Extras,
# Cross-review seat).
#
# The model is the newest gemini-N-neon-high that `agy models` lists at run time (highest N, compared as numbers),
# else the pinned AGY_FALLBACK_MODEL; never agy's own default. The call, from an empty directory, with the prompt on
# stdin: agy --input-format stream-json --output-format stream-json --print-timeout <N>s --mode plan --sandbox
# --effort high --model <model> --settings '{"artifactReviewPolicy":"always-proceed","permissions":{"deny":[...]}}' -p= < stdin.jsonl.
# stdin.jsonl is ONE line, {"event":"user","message":{"content":"<prompt>"}}, written from the prompt file by
# python3, so the prompt is never in a process argument (another local account could read it with ps), in a
# shell variable or in a command substitution. -p= must be attached and empty: a detached -p takes the next flag
# as its value. A prompt that is not valid UTF-8 is not sent (reported unavailable). stdout is NDJSON step_update
# events ending in {"event":"result","result":{...}}; the inner object has the fields of `--output-format json`
# (status, response, error, num_turns, usage, finished_reason, denied_actions) and is classified from the last
# such line. A message over 180000 bytes as sent (the size of stdin.jsonl, where non-ASCII text takes up to 12 bytes a character (\uXXXX, a surrogate pair outside the BMP)) is not sent: agy truncates a longer message without saying so. The seat's own limit (MAX_BYTES,
# 600 KB) comes first. Every tool is denied in print
# mode already (no permissions.allow); the settings also carry an explicit deny rule for each action agy knows
# (command, read_file, write_file, mcp, read_url; probed on 1.5.25, where `file` and `url` are rejected as
# unknown). Never add an allow or ask rule here. Before each run `agy usage` (no model call, no repository
# content) is read for a spent Gemini limit; a failed check never blocks the run.
# All three agy calls (usage, models and the review) run with HOME=<out-dir>/home, a private directory inside the seat's
# temporary directory: agy then starts no MCP server and loads no plugin, hook or user setting of the real agy
# home (a server that never connects hangs print mode), and its own state and conversation history end up in
# that directory and are deleted with the run (checked on agy 1.5.25: nothing is written under the real ~/.gemini). Where $HOME/Library/Keychains exists (macOS: the login keychain is
# found through HOME) the private home links only that; nothing is linked elsewhere, and a Linux sign-in kept
# under the real HOME is untested. HOME reaches agy through the runner's env file (run_limited's seventh argument),
# so argv holds only the agy path and its flags. The CLI is found by find_cli (the seat).
# Facts probed on agy 1.5.25: exit 0 success (also with every tool denied and an empty response), 1 sign-in
# failure, 2 usage error, 3 print timeout; an MCP server that never connects hangs print mode.
# Contract: adapter_run <prompt-file> <empty-dir> <out-dir> <limit-s> writes <out-dir>/result (put lines:
# title, model, effort, status reported|unavailable, handed yes|no, reason, reset, note) and, when it reports,
# <out-dir>/report.md. handed=yes means a process started with the prompt.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  echo "cross-review-antigravity.sh is an adapter that scripts/cross-review.sh sources; run scripts/cross-review.sh instead" >&2
  exit 2
fi

# agy_usage_read <usage-output-file>: prints key=value lines for the Gemini limits in `agy usage`: exhausted=<name>
# and exhausted_reset=<latest ISO reset among the limits at 0%>, earliest_reset=<earliest reset of any Gemini
# limit>, seen=1 when a Gemini limit line was read. Lines for other models are ignored.
agy_usage_read() {
  python3 -I - "$1" <<'PY'
import re, sys
iso = re.compile(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ")
seen, spent, resets = False, [], []
for line in open(sys.argv[1], encoding="utf-8", errors="replace"):
    f = [x.strip() for x in line.split("\t")]
    if len(f) < 4 or not f[0].startswith("Gemini"):
        continue
    m = re.fullmatch(r"(\d+)%", f[2])
    if not m:
        continue
    seen = True
    reset = f[3] if iso.fullmatch(f[3]) and not f[3].startswith("1970-") else ""
    if reset:
        resets.append(reset)
    if int(m.group(1)) == 0:
        spent.append((reset, f[1]))
if seen:
    print("seen=1")
if resets:
    print("earliest_reset=" + min(resets))
if spent:
    reset, name = max(spent)
    print("exhausted=" + re.sub(r"[^ -~]", "?", name))
    print("exhausted_reset=" + reset)
PY
}

AGY_FALLBACK_MODEL=gemini-4-neon-high

# agy_newest_neon <models-output-file>: prints the newest gemini-N-neon-high named first on a line (N compared as
# numbers, so 10 beats 4.5), or nothing.
agy_newest_neon() {
  python3 -I - "$1" <<'PY'
import re, sys
best = None
for line in open(sys.argv[1], encoding="utf-8", errors="replace"):
    f = line.split()
    m = re.fullmatch(r"gemini-(\d+(?:\.\d+)*)-neon-high", f[0]) if f else None
    if m:
        key = tuple(int(x) for x in m.group(1).split("."))
        if best is None or key > best[0]:
            best = (key, f[0])
if best:
    print(best[1])
PY
}

# agy_classify <stdout-file> <stderr-file> <exit-code> <limit-s> <report-file> <earliest-reset>: reads what a main
# run left and prints status=, reason= and reset= lines; writes the response to <report-file> only when it reports.
agy_classify() {
  python3 -I - "$@" <<'PY'
import json, re, sys
out_f, err_f, rc, limit, report, earliest = sys.argv[1:7]
rc, limit = int(rc), int(limit)
try:
    stdout = open(out_f, encoding="utf-8", errors="replace").read()
    stderr = open(err_f, encoding="utf-8", errors="replace").read()
except OSError:
    stdout = stderr = ""


def done(reason, reset=""):
    print("status=unavailable")
    print("reason=" + reason)
    print("reset=" + reset)
    sys.exit(0)


obj = None  # the "result" object of the last {"event":"result","result":{...}} line
for line in stdout.splitlines():
    try:
        ev = json.loads(line)
    except ValueError:
        continue
    if isinstance(ev, dict) and ev.get("event") == "result" and isinstance(ev.get("result"), dict):
        obj = ev["result"]
ae = {}
for line in stderr.splitlines():
    if line.startswith("AGY_ERROR:"):
        try:
            ae = json.loads(line[len("AGY_ERROR:"):])
        except ValueError:
            ae = {}
        if not isinstance(ae, dict):
            ae = {}
        break
obj_d = obj or {}


def text(v):
    return v if isinstance(v, str) else ""


err_text = " ".join(text(x) for x in (obj_d.get("error"), ae.get("short_error"), ae.get("reason"), ae.get("status")))
if rc == 124:
    done("no answer within %d s (startup hung?)" % limit)
if rc == 2:
    done("agy rejected the invocation (exit 2: a changed CLI?)")
if re.search(r"authentication failed", stderr + " " + err_text, re.I):
    done("not signed in (run `agy` once) (isolated home: agy runs with a private HOME, which may hide your sign-in)")
if obj is None:
    done("unreadable output (exit %d)" % rc)
turns = obj.get("num_turns") or 0
usage = obj.get("usage") if isinstance(obj.get("usage"), dict) else {}
tokens = usage.get("total_tokens") or 0
if text(ae.get("status")) == "RESOURCE_EXHAUSTED" or re.search(r"quota|exhausted|rate[ _-]?limit|too many requests", err_text, re.I):
    done("quota or rate limit", earliest)
timeout = rc == 3 or obj.get("finished_reason") == "print_timeout" or ae.get("reason") == "print_timeout"
if timeout and turns == 0 and tokens == 0:
    done("startup hung: no turn and no token before the print timeout (is agy signed in?)")
if timeout:
    done("timed out after %d s (partial response discarded)" % limit)
response = text(obj.get("response"))
if obj.get("status") == "SUCCESS" and rc == 0 and not response.strip():
    denied = obj.get("denied_actions") if isinstance(obj.get("denied_actions"), list) else []
    names = [text(d.get("display_name") or d.get("action")) for d in denied if isinstance(d, dict)]
    names = [n for n in names if n][:3]
    k = len(denied)
    if k:
        done("no response (%d tool call%s denied%s)" % (k, "" if k == 1 else "s", ": " + ", ".join(names) if names else ""))
    done("no response")
if obj.get("status") == "SUCCESS" and rc == 0:
    with open(report, "w", encoding="utf-8") as f:
        f.write(response)
    print("status=reported")
    sys.exit(0)
if obj.get("status") == "ERROR":
    done("error: " + (text(obj.get("error")) or text(ae.get("short_error")) or "no message")[:80])
done("failed (exit %d)" % rc)
PY
}

adapter_run() {
  local prompt=$1 empty=$2 out=$3 limit=$4 start=$SECONDS size bin rc rest ptimeout k v earliest="" spent="" spent_reset=""
  local seen=0 model="" note=""
  put "$out" title Antigravity
  put "$out" model "$AGY_FALLBACK_MODEL"
  put "$out" effort high
  bin=$(find_cli agy) # an absolute path: CROSS_REVIEW_AGY_BIN, PATH, or the usual places a non-login PATH lacks
  if [[ -z "$bin" ]]; then
    put "$out" status unavailable
    put "$out" handed no
    put "$out" reason "not installed"
    return 0
  fi
  # The one stream-json message agy reads on stdin. Strict decoding: a prompt that is not valid UTF-8 would
  # be changed on the way, so it is not sent. A diff is decoded by the seat with replacement characters, so it
  # always passes; a plan file is written as it is, so a plan with invalid UTF-8 ends here.
  python3 -I - "$prompt" "$out/stdin.jsonl" <<'PY'
import json, sys
try:
    text = open(sys.argv[1], "rb").read().decode("utf-8", errors="strict")
except UnicodeDecodeError:
    sys.exit(3)
with open(sys.argv[2], "w", encoding="ascii") as f:
    f.write(json.dumps({"event": "user", "message": {"content": text}}) + "\n")
PY
  rc=$?
  if ((rc != 0)); then
    rm -f "$out/stdin.jsonl"
    put "$out" status unavailable
    put "$out" handed no
    if ((rc == 3)); then put "$out" reason "prompt is not valid UTF-8"; else put "$out" reason "cannot prepare the prompt"; fi
    return 0
  fi
  # agy accepts a longer stream-json message but silently cuts it (probed on 1.5.25: 263981 bytes in, the first
  # ~187650 seen by the model, which then reviewed a truncated diff), so a longer message is not sent at all. The
  # size is that of the line agy reads (non-ASCII text grows to up to 12 bytes a character (\uXXXX, a surrogate pair outside the BMP)), not of the prompt.
  size=$(wc -c <"$out/stdin.jsonl" | tr -d ' ')
  if ((size > 180000)); then
    rm -f "$out/stdin.jsonl"
    put "$out" status unavailable
    put "$out" handed no
    put "$out" toolarge 180000 # the seat says so in the owed record: waiting does not help
    put "$out" reason "prompt $size bytes (as sent) over agy's 180000-byte message limit (agy truncates longer input)"
    return 0
  fi
  # A private HOME for both agy calls, inside the seat's 0700 temporary directory (removed with it): no MCP server,
  # plugin, hook or user setting from the real agy home is loaded, and agy's own state and conversation history
  # stay here. Where the login keychain is found through HOME (macOS), only that is linked.
  mkdir -p "$out/home" || return 1
  if [[ -d "${HOME:-/nonexistent}/Library/Keychains" ]]; then
    mkdir -p "$out/home/Library" && ln -s "$HOME/Library/Keychains" "$out/home/Library/Keychains"
  fi
  if ! printf 'HOME=%s\0' "$out/home" 2>/dev/null >"$out/env.z"; then
    put "$out" status unavailable
    put "$out" handed no
    put "$out" reason "cannot prepare the agy home"
    return 0
  fi
  if ((limit < $(scaled 60))); then
    put "$out" status unavailable
    put "$out" handed no
    put "$out" reason "not tried (time budget)"
    return 0
  fi
  # Preflight: a spent Gemini limit or a missing sign-in is known before the prompt is handed over.
  printf '%s\0' "$bin" usage >"$out/usage.argv.z"
  run_limited "$(scaled 15)" "$empty" /dev/null "$out/usage.out" "$out/usage.err" "$out/usage.argv.z" "$out/env.z"
  rc=$?
  if ((rc == 126 || rc == 127)); then # 126: the runner could not start agy; 127: agy itself said so (no prompt was sent)
    put "$out" status unavailable
    put "$out" handed no
    put "$out" reason "agy could not be started (exit $rc)"
    return 0
  fi
  if ((rc != 0)) && grep -Eiq 'authenticat' "$out/usage.out" "$out/usage.err" 2>/dev/null; then
    put "$out" status unavailable
    put "$out" handed no
    put "$out" reason "not signed in (run \`agy\` once) (isolated home: agy runs with a private HOME, which may hide your sign-in)"
    return 0
  fi
  if ((rc == 0)); then
    while IFS='=' read -r k v; do
      case "$k" in
        earliest_reset) earliest=$v ;;
        exhausted) spent=$v ;;
        exhausted_reset) spent_reset=$v ;;
        seen) seen=1 ;;
      esac
    done < <(agy_usage_read "$out/usage.out")
  fi
  if [[ -n "$spent" ]]; then
    put "$out" status unavailable
    put "$out" handed no
    put "$out" reason "quota: $spent 0%, resets ${spent_reset:-unknown}"
    put "$out" reset "$spent_reset"
    return 0
  fi
  ((seen)) || note="usage unknown"
  # The model, looked up now: agy's default is not what the seat pins (no model call, no repository content).
  printf '%s\0' "$bin" models >"$out/models.argv.z"
  if run_limited "$(scaled 15)" "$empty" /dev/null "$out/models.out" "$out/models.err" "$out/models.argv.z" "$out/env.z"; then
    model=$(agy_newest_neon "$out/models.out")
  fi
  if [[ -z "$model" ]]; then
    model=$AGY_FALLBACK_MODEL
    note="${note:+$note; }model fallback: no Neon in agy models"
  fi
  put "$out" model "$model"
  [[ -z "$note" ]] || put "$out" note "$note"
  rest=$((limit - (SECONDS - start)))
  if ((rest < $(scaled 60))); then
    put "$out" status unavailable
    put "$out" handed no
    put "$out" reason "not tried (time budget)"
    return 0
  fi
  ptimeout=$((rest - $(scaled 45)))
  ((ptimeout < 1)) && ptimeout=1
  printf '%s\0' "$bin" --input-format stream-json --output-format stream-json --print-timeout "${ptimeout}s" --mode plan \
    --sandbox --effort high --model "$model" \
    --settings '{"artifactReviewPolicy":"always-proceed","permissions":{"deny":["command(*)","read_file(*)","write_file(*)","mcp(*)","read_url(*)"]}}' \
    -p= >"$out/argv.z"
  run_limited "$rest" "$empty" "$out/stdin.jsonl" "$out/stdout" "$out/stderr" "$out/argv.z" "$out/env.z"
  rc=$?
  if ((rc == 126)); then # the runner's own pre-start failure (env file, argv file, exec): nothing was handed over
    put "$out" status unavailable
    put "$out" handed no
    put "$out" reason "agy could not be started (exit 126)"
    return 0
  fi
  put "$out" handed yes
  if ((rc == 127)); then # agy started with the prompt on stdin and then said it could not run: the prompt may have left
    put "$out" status unavailable
    put "$out" reason "agy exited 127 after starting"
    return 0
  fi
  agy_classify "$out/stdout" "$out/stderr" "$rc" "$rest" "$out/report.md" "$earliest" >"$out/class"
  while IFS='=' read -r k v; do
    case "$k" in
      status | reason) put "$out" "$k" "$v" ;;
      reset) [[ -z "$v" ]] || put "$out" reset "$v" ;;
    esac
  done <"$out/class"
  [[ "$(res "$out" status)" == reported ]] || rm -f "$out/report.md"
  return 0
}
