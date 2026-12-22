#!/usr/bin/env bash
# The Codex provider of the cross-review seat (the codex extra): OpenAI Codex, a different model family from
# the Claude reviewer. Sourced by scripts/cross-review.sh, never run on its own: on, this file is
# scripts/cross-review-codex.sh; off, it waits in .claude/optional/. `scripts/extras.sh on codex` moves it.
# The seat checks it against the base branch before it runs (docs/rollout.md, Extras, Cross-review seat).
#
# Pinned (Nov 2026; sources: docs/rollout.md, Extras, Cross-review seat): gpt-6.1-sol, effort high. Never
# `ultra` (in Codex it fans out to subagents: unbounded cost and latency) and never `max`. Cost comes from the
# ChatGPT plan's general limits, or per token with an API key.
# Codex flags: exec -C <empty dir> -m <model> -c model_reasoning_effort="<effort>" -s read-only --ephemeral
# --ignore-user-config --skip-git-repo-check -o <file> -; the prompt is on stdin, the process starts in the
# empty directory and no repository file is read.
# Contract: adapter_run <prompt-file> <empty-dir> <out-dir> <limit-s> writes <out-dir>/result (put lines:
# title, model, effort, status reported|unavailable, handed yes|no, reason, reset, and toolarge=<bytes> when the
# prompt was refused for its size) and, when it reports, <out-dir>/report.md. handed=yes means a process started
# with the prompt.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  echo "cross-review-codex.sh is an adapter that scripts/cross-review.sh sources; run scripts/cross-review.sh instead" >&2
  exit 2
fi

adapter_run() {
  local prompt=$1 empty=$2 out=$3 limit=$4 rc last limitline bin
  put "$out" title Codex
  put "$out" model gpt-6.1-sol
  put "$out" effort high
  bin=$(find_cli codex) # an absolute path: CROSS_REVIEW_CODEX_BIN, PATH, or the usual places a non-login PATH lacks
  if [[ -z "$bin" ]]; then
    put "$out" status unavailable
    put "$out" handed no
    put "$out" reason "not installed"
    return 0
  fi
  printf '%s\0' "$bin" exec -C "$empty" -m gpt-6.1-sol -c 'model_reasoning_effort="high"' -s read-only --ephemeral \
    --ignore-user-config --skip-git-repo-check -o "$out/report.md" - >"$out/argv.z"
  run_limited "$limit" "$empty" "$prompt" "$out/stdout" "$out/stderr" "$out/argv.z"
  rc=$?
  if ((rc == 126)); then # the runner's own pre-start failure (argv file, exec): codex never ran, nothing was handed over
    put "$out" status unavailable
    put "$out" handed no
    put "$out" reason "codex could not be started (exit 126)"
    return 0
  fi
  put "$out" handed yes
  last=$(grep -v '^[[:space:]]*$' "$out/stderr" 2>/dev/null | tail -n 1 | cut -c1-80)
  # A limit is only the CLI's own error line (`ERROR: You've hit your usage limit. …`): stderr also carries the
  # model's text, and a review that mentions usage limits is no limit.
  limitline=$(grep -Ei '^ERROR: .*(usage limit|rate limit|too many requests|429|quota)' "$out/stderr" 2>/dev/null | tail -n 1 | cut -c1-80)
  if ((rc == 124)); then
    put "$out" status unavailable
    put "$out" reason "timed out after $limit s"
  elif ((rc != 0)) && [[ -n "$limitline" ]]; then
    put "$out" status unavailable
    put "$out" reason "quota or rate limit; codex says: $limitline"
  elif ((rc != 0)) && grep -Eiq 'not logged in|log ?in|unauthori[sz]ed|401|authenticat' "$out/stderr" 2>/dev/null; then
    put "$out" status unavailable
    put "$out" reason "not signed in (\`codex login\`)"
  elif ((rc != 0)); then
    put "$out" status unavailable
    put "$out" reason "failed (exit $rc: $last)"
  elif [[ ! -s "$out/report.md" ]]; then
    put "$out" status unavailable
    put "$out" reason "no response"
  else
    put "$out" status reported
    return 0
  fi
  rm -f "$out/report.md"
  return 0
}
