#!/usr/bin/env bash
# The headless Claude provider of the cross-review seat (the claude extra): the last fallback, for when Codex and
# Antigravity cannot review. Same model family as the session, so it is a second pass, not a cross-model opinion.
# Sourced by scripts/cross-review.sh, never run on its own: on, this file is scripts/cross-review-claude.sh; off, it
# waits in .claude/optional/. `scripts/extras.sh on claude` moves it. The seat checks it against the base branch
# before it runs (docs/rollout.md, Extras, Cross-review seat).
#
# The model is CROSS_REVIEW_CLAUDE_MODEL (the seat checks its shape; default opus), at the CLI's default effort; the
# report header names the model that served the review when the CLI's JSON says it, else the configured one. The
# call, from the seat's empty directory (as for every provider: a project .claude/settings.json, hook or CLAUDE.md
# in the change under review is never loaded), with the prompt on stdin: claude -p --model <m> --tools Read,Grep,Glob
# --allowedTools Read Grep Glob --permission-mode dontAsk --strict-mcp-config --no-session-persistence --verbose
# --output-format json. Read-only tools only:
# no Bash, Edit, Write or WebFetch, and no MCP server. No Bash at all: a prefix rule such as Bash(git diff:*) also
# allows `git diff --output=<path>`, which writes a file; the prompt already holds the diff, the log and the pull
# request. Ceiling: the Read tool can open any file the account can read, as Codex's read-only sandbox can.
# JSON with no result row, or with a result row that has is_error true, is no review: the next seat runs.
# A limit is only the CLI's own line (`Claude AI usage limit reached…`, `You've hit your limit…`) with a failed
# exit: a review that quotes such a line is still a review.
# Contract: adapter_run <prompt-file> <empty-dir> <out-dir> <limit-s> writes <out-dir>/result (put lines: title,
# model, effort, status reported|unavailable, handed yes|no, reason) and, when it reports, <out-dir>/report.md.
# handed=yes means a process started with the prompt.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  echo "cross-review-claude.sh is an adapter that scripts/cross-review.sh sources; run scripts/cross-review.sh instead" >&2
  exit 2
fi

adapter_run() {
  local prompt=$1 empty=$2 out=$3 limit=$4 rc bin last served
  put "$out" title Claude
  put "$out" model "$CLAUDE_MODEL"
  put "$out" effort default
  bin=$(command -v claude 2>/dev/null)
  if [[ "$bin" != /* ]] || in_repo "$bin"; then # a PATH entry inside the repo is not a CLI
    put "$out" status unavailable
    put "$out" handed no
    put "$out" reason "not installed"
    return 0
  fi
  printf '%s\0' "$bin" -p --model "$CLAUDE_MODEL" --tools Read,Grep,Glob --allowedTools Read Grep Glob \
    --permission-mode dontAsk --strict-mcp-config --no-session-persistence --verbose --output-format json >"$out/argv.z"
  run_limited "$limit" "$empty" "$prompt" "$out/stdout" "$out/stderr" "$out/argv.z"
  rc=$?
  if ((rc == 126)); then # the runner's own pre-start failure: claude never ran, nothing was handed over
    put "$out" status unavailable
    put "$out" handed no
    put "$out" reason "claude could not be started (exit 126)"
    return 0
  fi
  put "$out" handed yes
  # The review text goes to <out>/text; the model of the last assistant row (--verbose lists the rows) is printed.
  # Output that is not JSON is kept as it is, and the header keeps the configured model. An error result leaves
  # <out>/is_error; its text stays, for the usage-limit check.
  served=$(
    python3 -I - "$out/stdout" "$out/text" "$out/is_error" <<'PY'
import json, re, sys
raw = open(sys.argv[1], "rb").read()
text, model = raw, ""
try:
    rows = json.loads(raw.decode("utf-8"))
except ValueError:
    pass
else:
    text = b""
    for r in rows if isinstance(rows, list) else [rows]:
        if not isinstance(r, dict):
            continue
        if r.get("type") == "result":
            if r.get("is_error") is True:
                open(sys.argv[3], "w").close()
            if isinstance(r.get("result"), str):
                text = r["result"].encode("utf-8", "replace") + b"\n"
        m = r.get("message") if r.get("type") == "assistant" else None
        m = m.get("model") if isinstance(m, dict) else None
        if isinstance(m, str) and re.match(r"[A-Za-z0-9][A-Za-z0-9._:/@-]*\Z", m):  # not "<synthetic>"
            model = m
open(sys.argv[2], "wb").write(text)
print(model)
PY
  ) || return 1
  [[ -n "$served" ]] && put "$out" model "$served"
  last=$(cat "$out/stderr" "$out/text" 2>/dev/null | grep -v '^[[:space:]]*$' | tail -n 1 | cut -c1-80)
  if ((rc == 124)); then
    put "$out" status unavailable
    put "$out" reason "timed out after $limit s"
  elif ((rc != 0)) && grep -Eq "^(Claude AI usage limit reached|You('|’)ve hit your (usage )?limit)" "$out/text" "$out/stderr" 2>/dev/null; then
    put "$out" status unavailable
    put "$out" reason "quota or usage limit"
  elif ((rc != 0)); then
    put "$out" status unavailable
    put "$out" reason "failed (exit $rc: $last)"
  elif [[ -e "$out/is_error" ]]; then
    put "$out" status unavailable
    put "$out" reason "error result: $last"
  elif [[ -z "$(tr -d '[:space:]' <"$out/text")" ]]; then
    put "$out" status unavailable
    put "$out" reason "no response"
  else
    cp -- "$out/text" "$out/report.md" || return 1
    put "$out" status reported
  fi
  return 0
}
