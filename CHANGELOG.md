# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). `scripts/install.sh` reads the version from the first `## [x.y]` heading below.

## [1.9] — unreleased

### Added

- The `antigravity` extra: an Antigravity (`agy`) second opinion beside Codex, through one cross-review seat. `scripts/cross-review.sh` (the renamed `codex-review.sh`) keeps the prompt, the gitleaks scan, the merge-base trust and the guard, and starts providers through adapters, `scripts/cross-review-codex.sh` and `scripts/cross-review-antigravity.sh` (dormant in `.claude/optional/`). The `cross-reviewer` agent, installed in every repo, relays it.
- Antigravity runs with a private, empty agy home inside the seat's temporary directory that links only `~/Library/Keychains` (where macOS keeps the login keychain): no MCP servers, plugins, hooks or user agy settings, and agy's local conversation files go to that private home and are deleted with the run (checked on agy 1.5.25: nothing is written under the real `~/.gemini`); what Google keeps server-side is outside the kit's control. On Linux nothing is linked, so a run may report "not signed in (… isolated home …)"; that sign-in is untested.
- The seat finds `codex` and `agy` beyond `PATH`: `CROSS_REVIEW_CODEX_BIN` and `CROSS_REVIEW_AGY_BIN` (an absolute path outside the repository, else exit 2), then `command -v`, then `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and `~/.npm-global/bin`; `scripts/extras.sh` uses the same lookup for its "CLI not installed" warnings. "Inside the repository" is decided by file identity (device and inode of the path and of each parent), not by its spelling, so a path in another case on a case-insensitive filesystem is still refused.
- Antigravity receives the prompt on stdin as one stream-json message (`--input-format stream-json --output-format stream-json`, an empty `-p=`), so no process argument holds the diff, and a message over 180000 bytes as sent (the size of that line, so non-ASCII text counts up to 12 bytes a character (\uXXXX, a surrogate pair outside the BMP)) is not sent to it at all (agy truncates a longer message without saying so; reported unavailable, and the fallback moves on; when Antigravity is the only provider the owed record says too large, turn on codex or split the change, not retry later). A prompt that is not valid UTF-8 (only a plan file can be: invalid bytes in a diff become U+FFFD) is not sent either.
- Fallback: when Codex is out of quota, hung, not signed in or not installed, the seat tries Antigravity inside the same 10-minute relay call, and the report says what happened to each provider (`seat:` line). `CROSS_REVIEW_MODE=both` runs both in parallel as one `## Cross review:` report with a `## Seat verdict` where the stricter verdict counts; `CROSS_REVIEW_HIGH_BOTH_UNTIL=<date>` does that for `high` only until a date; `CROSS_REVIEW_ORDER` and `CROSS_REVIEW_BUDGET` set the order and the seconds for the whole run.
- The provider runner's own start failures (an unreadable env or argv file, a command that cannot be executed) end with exit 126 and mean nothing was handed over; an agy that exits 127 after starting with the prompt on stdin is reported as `unavailable, prompt handed over`.
- A run no provider could review exits 6 and prints a `## Cross review owed:` record (each provider's reason, the earliest known reset, when to retry), saved as `docs/reviews/…-owed.md`.
- Each high or release review ends with `VERDICT: MERGE`, `VERDICT: NEEDS FIXES` or `VERDICT: BLOCK`.
- Report kinds `-antigravity.md`, `-antigravity-plan.md`, `-cross.md`, `-cross-plan.md` and `-owed.md`; with metrics on, `check.sh doctor` prints one line per provider (reports, fixed, dismissed, verdicts, block rate) and the cross reviews still owed.
- `scripts/extras.sh status` warns when antigravity is on without the `agy` CLI, and while the retired 1.8 relay (`scripts/codex-review.sh`, `.claude/agents/codex-reviewer.md`) is still there.
- The `roadmap` extra (`scripts/extras.sh on roadmap`): a module for planning work from GitHub issues. It arrives dormant in `.claude/optional/roadmap/` and lives at `scripts/roadmap/` once on. Every GitHub write is a dry run unless you pass `--apply`; the module calls GitHub only through `gh`, creates and links, and never updates or deletes a board field, label or milestone. It needs python3 and `gh` signed in with the `project` scope (`gh auth refresh -s project`).
  - `roadmap.sh init` copies `project.config.yml`, `docs/ROADMAP.md` and `docs/RULES.md` (never overwriting); `check --offline` validates the config, which is a small subset of YAML that fails closed, with the line of each problem; `get <key>` prints one value.
  - `roadmap.sh bootstrap [--apply]` creates the labels, milestones and a board linked to the repo with Priority, Effort and Workstream fields. A second `--apply` writes nothing; a cut-off run resumes; a create that failed with no clear answer is checked against GitHub before it is repeated. It never changes the Status field or any field that exists: it ends with the Status and workflow steps a person does by hand and exits 3 while any remain. `check` without `--offline` is the read-only form.
  - `roadmap.sh adopt extract | import | freeze` turns a TODO or open-items file into one issue per entry on the board, with fields and parent links, then marks the file as frozen with a link to each issue. `import.json` is the plan you review and edit, and can be written by hand. `adopt extract` sends the document's text to the model vendor (default model `haiku`, no tools, outside the repo); `import` and `freeze` never contact a model.
  - `scripts/roadmap/merge-when-green.sh <pr> <sha-prefix> [--method merge|squash|rebase] [--timeout-min N] [--apply]` (the prefix is at least 12 hex digits of the reviewed head) merges one pull request only when the same set of checks on its exact head has passed on two polls in a row (and GitHub's overall state is SUCCESS when it gives one), never when there are no checks, and never if the head moved. A check registered later than a poll can still be missed: make the checks that matter required in branch protection.
  - `scripts/roadmap/cleanup.sh [--apply]` removes merged, clean, idle worktrees under `.claude/worktrees/` and local branches merged into the base branch; everything else is only reported, and no git command runs in a worktree whose `.git` does not point into this repository's own admin directory for it. The dry run lists every action `--apply` would take. `roadmap.sh`, `merge-when-green.sh` and `cleanup.sh` refuse (exit 2) when run from the dormant `.claude/optional/roadmap/`.
  - The roadmap protocol (start from the issue, branch `<type>/<issue>-<slug>`, one issue per session, no merge by an agent) is in `docs/rollout.md`, Extras, roadmap; `CLAUDE.md` gains one clause pointing to it. The operator guide is the module's `README.md`.
- `scripts/extras.sh status` warns, while roadmap is on, when `gh` is missing, or `project.config.yml` is missing or fails `roadmap.sh check --offline`; `check.sh doctor` shows those as warnings.
- `settings.json` denies an agent running `scripts/roadmap/merge-when-green.sh` (every call, the dry run included) or `scripts/roadmap/cleanup.sh --apply`, with a leading `bash` or `./`, and the merge also through `python3 [-I] scripts/roadmap/roadmap.py merge-when-green`. Deny rules prevent accidents, not attacks: other spellings are not covered.
- Environment variables `ROADMAP_GH_TIMEOUT` (seconds for one `gh` call, default 60) and `ROADMAP_WAIT_SCALE` (a multiplier for every retry wait, default 1) are documented in the module's scripts.

- `AGENTS.md` (closes #1): a short file for Codex, Antigravity and other agents. It points to `CLAUDE.md`, `docs/conventions.md` and `docs/open.md` instead of copying them, and states the review seat's rules (report only, the `VERDICT:` line, where reports go) and that `codex` or `agy` may need a full path.
- Atomic sessions, in the roadmap extra: `docs/RULES.md` gains a Prod checks ride the release section and a Session flow with a 🏁 finish line and `Closes`/`Refs` rules; `roadmap.sh init` also seeds `.github/pull_request_template.md` (a `Prod check:` first line, a `Seats:` line); `scripts/roadmap/release-prod-checks.sh <last verified release> [<head>]` maps every first-parent commit to its merged pull request and exits 1 on an unmapped commit, a failed `gh` call or a missing or invalid line; `cleanup.sh` copies a worktree's untracked `docs/reviews/*.md` to the main checkout before anything is removed and never uses `--force`.
- `scripts/session-drift-hook.sh`, a core `UserPromptSubmit` hook (a no-op while roadmap is off): one line of context when the branch's issue is closed or the session is older than `SESSION_MAX_HOURS` (default 12). It always exits 0.
- Review seats by risk tier (`docs/rollout.md`, Review seats): on Low and Medium one cross-review, `scripts/cross-review.sh diff <base>` (`high` without the both-on-High window), replaces the reviewer agent when a provider extra is on, and the reviewer agent is the fallback on exit 3 or 6; High is the cross-review, then the reviewer agent once, on `model: "fable"` when profiles is on. The cross-review is the gate on Low and Medium and a second opinion elsewhere.
- Spec to writer: the planner's blueprint gains Non-goals, Invariants, Done when and Out of scope, and a first line `> Needs owner first.` when Questions is not empty; the writer makes no design choice the blueprint leaves open and stops with `Trigger: spec gap`. With roadmap on, the main session posts the blueprint as one `## Implementation spec` issue comment and briefs the writer with only that.

- The review loop (#40, part A). `scripts/cross-review.sh delta <from> <to>` re-checks only the fix commits made after a review, against the findings they answer: the prompt holds the fix diff, the commit messages, the review reports under `docs/reviews/` that `<to>` holds, the pull request's body and comments (`gh pr view`, when it works) and a severity rubric; with neither a review report there nor, in the pull request, a review report or a `## Review record` that names a finding it exits 2. Every mode now refuses a `TMPDIR` inside the repository (exit 2), so a provider's empty directory never sits under the change. The report starts `delta: fixed` or `delta: not fixed`, then one line per earlier finding (`fixed|partly|not fixed|parked`), then `NEW [Severity] file:line` lines, then `Not checked:`; a response without that first line is no review, so the next provider runs. Delta reports are saved as `docs/reviews/…-<sha>-delta-r<n>.md`, a new round each time, never overwritten.
- The delta rule, the review record and routing by tier and writer model (`docs/rollout.md`, Review seats): a delta fails only on a missing or partial production fix, an untested Critical or Important fix, a new Critical or Important or a regression the fix introduced, or a wrong `Prod check:` line or deploy note; everything else goes into one follow-up issue. The roadmap pull request template ends with `## Review record`, and `docs/RULES.md` gains the delta step. High routes to Codex plus a Claude reviewer one tier above the writer (Fable for an Opus or Sonnet writer).
- The `claude` extra: a headless Claude seat (`scripts/cross-review-claude.sh`), the last fallback behind Codex and Antigravity, from an empty directory (no project settings or hooks of the change under review load) with read-only tools only (Read, Grep, Glob; no Bash, because a `Bash(git diff:*)` rule also allows `git diff --output=<path>`, a file write). With it on, a run is owed only when all three fail. `CROSS_REVIEW_CLAUDE_MODEL` sets its model (default `opus`, the alias, which follows new releases); the report header names the model that served the review, when the CLI reports it.

### Changed

- The codex extra is now the adapter `scripts/cross-review-codex.sh`, and `scripts/extras.sh on|off codex` moves it. A repo that had the codex relay on keeps codex on through the upgrade.
- Providers are stopped by the seat itself, not by `timeout` or `gtimeout`, so a hung provider can no longer run past the relay's call on a Mac without coreutils.
- A provider that fails, times out or returns nothing no longer exits 1: the seat moves on, or exits 6 when none is left.
- Antigravity runs the newest `gemini-N-neon-high` that `agy models` lists at run time (pinned fallback `gemini-4-neon-high`), not `agy`'s default; the report header names the model.
- A usage limit is read only from a CLI's own error line (Codex: `ERROR: … usage limit …`; Claude: its own limit line), so a review that mentions usage limits is no longer taken for one.
- `CROSS_REVIEW_ORDER` defaults to `codex,antigravity,claude`; the seat line names `claude` too (`off` until the extra is on).
- The seat refuses (exit 5) when `scripts/cross-review.sh`, an adapter or `cross-reviewer.md` differs from the merge-base, and removes NUL bytes before the secret scan so every provider receives the bytes that were scanned.
- An extra may be a directory. `scripts/extras.sh` moves the whole of `.claude/optional/roadmap/` to `scripts/roadmap/` and back, and refuses (exit 1) when both exist. `scripts/install.sh --upgrade` follows where the repo keeps it: a file new in the kit lands in `scripts/roadmap/` while the module is on, and a repo's own `scripts/roadmap/` is never adopted, even when the manifest lists the module and its dormant directory was deleted (it is the module's own `roadmap.sh` at `scripts/roadmap/` that marks it on).
- `TAILOR.md` says to leave roadmap off while tailoring.

### Upgrade notes

- New `AGENTS.md`. A repo that already has one gets `AGENTS.md.kit` to merge by hand; add the three "Read first" pointers and the review-seat section.
- `scripts/codex-review.sh` and the `codex-reviewer` agent are replaced by `scripts/cross-review.sh` and the `cross-reviewer` agent, which is installed in `.claude/agents/` in every repo and exits 3 while no provider extra is on, or none is in `CROSS_REVIEW_ORDER`. The upgrade lists `scripts/codex-review.sh` and `codex-reviewer.md` as retired and leaves them; delete both after the merge (`scripts/extras.sh status` warns while either is there). Until you do, a session can still pick the old relay, which runs the old script. `scripts/extras.sh off codex` refuses while `.claude/agents/codex-reviewer.md` is there, because moving the adapter would not stop the old relay.
- The codex extra keeps its state: a repo with `.claude/agents/codex-reviewer.md` gets `scripts/cross-review-codex.sh` (codex on); otherwise the adapter arrives in `.claude/optional/` (off). `scripts/extras.sh on|off codex` now moves that adapter.
- If you changed `codex-review.sh` or `codex-reviewer.md`, carry the change over by hand: prompt, scan and trust are in `scripts/cross-review.sh`; the Codex model, effort and flags in `scripts/cross-review-codex.sh`; the relay's model and effort in `.claude/agents/cross-reviewer.md`.
- `.claude/settings.json`: the SubagentStop matcher gains `cross-reviewer`. A tailored copy comes with a `.kit` file: merge that line, or cross-review reports are not saved. To choose providers, set `CROSS_REVIEW_ORDER`, `CROSS_REVIEW_MODE` or `CROSS_REVIEW_HIGH_BOTH_UNTIL` in its `env` block; the guard allows no `VAR=…` prefix on the command.
- Commit the upgrade on the base branch before the first cross-review: until the merge-base has `scripts/cross-review.sh`, the adapters and `cross-reviewer.md`, every run refuses with exit 5 (the review tooling changed).
- Exit codes: a provider that fails, times out or returns nothing no longer exits 1. When no provider in the order could review, the run exits 6 and prints a `## Cross review owed:` record, saved as `docs/reviews/…-owed.md`. A missing Codex CLI with codex the only provider now exits 6, not 3. Update any script or CI that reads the old codes.
- Reports: single-provider reports keep their names (`*-codex.md`, `*-codex-plan.md`), and `*-antigravity.md` and `*-antigravity-plan.md` are new. A run in `both` mode is one `*-cross.md` (or `*-cross-plan.md`) with one block per provider and a seat verdict. Existing reports are counted as before. With metrics on, `check.sh doctor` keeps the `codex (30d)` line, now `codex (30d): reports N fixed F dismissed X verdicts V` (`block B (P%)` is added after it when V is above 0; reports from before 1.9 count with verdicts 0), prints the same line for `antigravity (30d)` once there is an Antigravity report, and `cross-review owed (30d): N open M` once there is an owed record (open: no later report of the same commit and kind; a plan-owed record closes on a plan report, a high or release one on a non-plan report). The Claude review counts leave out all of these.
- Each high or release review now ends with `VERDICT: MERGE`, `VERDICT: NEEDS FIXES` or `VERDICT: BLOCK`. When a provider leaves it out, the seat adds `VERDICT: NEEDS FIXES` and says so.
- Provider calls no longer use `timeout` or `gtimeout`. The seat stops a provider and its child processes at the provider's limit itself (python3; members left in the group after a normal exit are stopped too), so on a Mac without coreutils a hung provider can no longer run past the relay's 10-minute call. With codex and antigravity both on in fallback, Codex gets up to 390 s instead of 540 s, so Antigravity still fits.
- To turn on Antigravity: install `agy`, sign in once interactively, run `scripts/extras.sh on antigravity`, and record it in `docs/decisions.md`; the plan text and diffs then leave for Google. Both `agy` calls run with a private HOME (no MCP servers, plugins, hooks or user agy settings; only the macOS login keychain is linked), so a user MCP server that never connects can no longer hang the run.
- A `TMPDIR` inside the repository now stops every cross-review with exit 2; set it outside the checkout.
- Review loop (#40, part A): run `scripts/cross-review.sh delta <reviewed sha> <fixed sha>` after every fix round and decide by the Delta rule in `docs/rollout.md`, Review seats. The relay brief `.claude/agents/cross-reviewer.md` names the delta form; a tailored copy gets a `.kit` to merge. A tailored `.github/pull_request_template.md` (roadmap) needs the `## Review record` section added by hand.
- The Antigravity report header now names the Neon model (`gemini-…-neon-high/high`), not `agy-default/high`; anything that matched the old header needs the new one. To turn on the Claude seat: `scripts/extras.sh on claude`, and record it in `docs/decisions.md`. A repo that set `CROSS_REVIEW_ORDER` keeps its order: add `claude` to it to use the seat.
- `scripts/cross-review.sh diff` is one review: with `CROSS_REVIEW_MODE=both` it now runs as `fallback`. `high`, `release`, `delta` and `plan` follow the mode as before. The Claude seat no longer reports JSON that has no result, or an error result, as a review.
- To compare providers for a while, set `CROSS_REVIEW_HIGH_BOTH_UNTIL=<date>` in the `env` block: High diffs run both providers through that date, then the mode returns to `CROSS_REVIEW_MODE` by itself.
- The module arrives dormant: nothing changes until you run `scripts/extras.sh on roadmap`. Once you copy the seeds with `init`, they are yours and are never overwritten.
- `.claude/settings.json` gains four deny rules, so a tailored copy comes with a `.kit` file: merge the four `scripts/roadmap/` lines into `permissions.deny`. `CLAUDE.md` gains one clause in the Workflow paragraph on extras; merge it into a tailored copy. `scripts/extras.sh` and `docs/rollout.md` are replaced unless you changed them.
- A repo that already has its own `scripts/roadmap/` keeps it; `scripts/extras.sh status` warns that both copies exist and `on roadmap` refuses until you keep one.
- If this repo uses the module, record it in `docs/decisions.md`; the upgrade session runs `scripts/extras.sh on roadmap` again when it is recorded.
- `.claude/settings.json` gains a `UserPromptSubmit` hook for `scripts/session-drift-hook.sh`; a tailored copy comes with a `.kit` file: merge the `UserPromptSubmit` block. The hook does nothing until roadmap is on.
- `roadmap.sh init` now also seeds `.github/pull_request_template.md`. In a repo that already ran `init`, run it again: it creates only the missing file and never overwrites. `docs/RULES.md` is yours, so merge the new Prod checks and Session flow text from `scripts/roadmap/templates/RULES.md` by hand.
- `scripts/cross-review.sh` gains the `diff` mode (the guard allows it) and `cross-reviewer.md` names it; set the seat's `Seats:` line on each pull request. `docs/rollout.md` says the cross-review is now the gate on Low and Medium, and allows `model: "fable"` on the High reviewer when profiles is on, the one exception to never passing `model`.

## [1.8.2] — 2026-12-03

### Added

- `scripts/check.sh doctor` warns when `node_modules` is a symlink: in a git worktree, tests then load packages from the checkout it points to and can pass on code the branch does not have.

### Fixed

- `scripts/lint-hook.sh` linted the lead's checkout after an edit in another git worktree, so the writer never saw its own lint errors and could be blocked (exit 2) by the lead's unrelated ones. An edit to a file in another worktree, beside the checkout or nested in it (`.claude/worktrees/<name>`), is now not linted by the hook; the writer's own `scripts/check.sh` run covers it. Nothing in the other worktree is run: the hook only resolves the edited path and looks for a `.git` entry in each directory up to the checkout.

### Upgrade notes

- `scripts/lint-hook.sh` now reads the hook JSON on stdin (`tool_input.file_path`, or `notebook_path` for NotebookEdit). Without a path, or without python3, it lints as before. An edit inside a git submodule of the checkout is skipped the same way, as `lint --changed` did not cover it.

## [1.8.1] — 2026-12-02

### Fixed

- `scripts/capture-review.sh` saved every report in the lead's checkout, named after that checkout's HEAD, even when the reviewed work was in another git worktree. A reviewer or stuck-writer report whose first line ends `— branch <branch> — commit <sha>` now lands in `docs/reviews/` of the one worktree that has that branch checked out; a security or Codex report (`— commit <sha>`) lands in the one worktree whose HEAD is that commit. With no such worktree, or none named, it is saved in the lead's checkout as before. The file name carries the header's commit, and a report saved outside the lead's checkout is announced with one session message carrying its absolute path.
- `scripts/capture-review.sh` left an empty report file and said nothing when the report held a character UTF-8 cannot encode (a lone surrogate escaped in the hook JSON); the report is now saved whole with that character written as `\ud800`.

### Upgrade notes

- The reviewer's heading is now `## Review: <change> — branch <branch> — commit <sha>` and the writer's `## STUCK: <change> — branch <branch> — commit <sha>`. A tailored `.claude/agents/reviewer.md` or `writer.md` comes with a `.kit` file: merge that heading line (and the sentence under it) or reports keep landing in the lead's checkout.
- Only the tokens ending the first line are read, `— branch <branch> — commit <sha>` or `— commit <sha>`; a `## Review: <branch> (<sha>)` heading from a downstream template is not parsed and falls back to the lead's checkout, and `— branch` in the change text is ignored unless it ends the line; security and Codex reports are never routed by branch. Any branch name git allows is matched; `<sha>` is 4 to 64 hex digits.
- Reports already saved in a lead's checkout stay where they are.
- Routing to another worktree needs git 2.36 or later (`git worktree list --porcelain -z`); with an older git every report is saved in the lead's checkout, as before.
- Another worktree is treated as untrusted (from the 1.8.1 security audit): the hook runs no git and no script there and only creates the report, without following symlinks; if `docs/reviews/` there is a symlink or cannot be made, the report is saved in the lead's checkout and the session is told. With the verify-review extra on, a report saved in another worktree gets `not run (other worktree)` and the session message says to check it by hand (running `scripts/verify-review.sh` inside that worktree runs the worktree's own code with your permissions, so do it only after checking its `scripts/` and `.git`); verify-review still runs automatically for reports saved in the lead's checkout, now with a 20 s timeout. PATH keeps only absolute entries.
- With the work in another worktree, the lead's `docs/reviews/` stays empty by design: the report is in the worktree that has the branch, and the session message gives its path. Commit it with the branch before removing the worktree: `git worktree remove --force` deletes untracked reports, and a plain remove deletes git-ignored ones.

## [1.8] — 2026-11-13

### Changed

- `scripts/codex-review.sh` sends Codex one prompt and nothing else: the diff with 20 lines of context (new untracked text files as added-file diffs, binaries named by git's "Binary files differ" line, untracked symlinks, directories and filtered files named only), the reviewer checklist and `docs/conventions.md` from the base branch. Codex starts in an empty directory; it no longer receives a copy of the repository. The script is about 40% shorter, with the same interface, exit-code meanings and report headings.
- The prompt is scanned once, from its own directory, with inline `gitleaks:allow` markers ignored and the base's `.gitleaks.toml`. A changed, deleted or untracked name matching a secrets file (`.env`, `*.pem`, `*.p12`, `id_rsa`, `id_ed25519`) refuses the run, as before.
- Release reviews run on `gpt-6.1-sol` at `high`, one call under 540 s; `gpt-6-astra` and its `gpt-6.1-sol`/`xhigh` fallback are gone.
- `docs/rollout.md`, codex: the 3.8 KB Egress paragraph is replaced by eight guarantees, each with a named test, and a one-line-each list of blind spots.
- `README.md` is shorter (599 to 449 lines): the sequence and improvement-loop diagrams, the vendor comparison table and the long upgrade paragraphs are gone (the detail is in `template/HOW-TO-USE.md` and `docs/research/`), the sample reviewer report moved to `docs/example-review.md`, and the security section is four bullets and a link to the new root `SECURITY.md` (what the kit guards, the Codex summary, the scanner-findings policy, how to report a vulnerability). Neither file is installed.
- Rule: a finding whose only effect is a secret passing the gitleaks pre-scan gets a line in the blind-spot list, not code; code changes only when a documented guarantee is false (`docs/decisions.md`, `docs/conventions.md`).

### Removed

- Two extras are retired. `stop-warning` (`scripts/check-stamp.sh`, the `Stop` hook and the two stamp lines in `scripts/check.sh`) and `stuck-detect.sh` (half of `profiles`: the `same failure N times` counter that wrapped every `check.sh` run) are no longer in the kit. `profiles` stays, with `set-models.sh`. The writer's first stop rule is now the plain one, the same check failing 3 times with the same error. Evidence in `docs/decisions.md`.
- After this every extra is exactly one file, so `scripts/extras.sh` loses `sync`, its hook editing and its `check.sh` line warnings (427 to 164 lines); nothing in the kit edits `.claude/settings.json` or `scripts/check.sh` any more, and `scripts/install.sh --upgrade` no longer runs `extras.sh sync`. `extras.sh on stop-warning` prints that the extra was retired in 1.8 and exits 1; `off stop-warning` prints it and exits 0. `KIT_STUCK_INNER` is gone.
- The tree export and everything it needed: the temporary index, the filter-driver smudge switch-off, the working-tree patch apply, the submodule pointer listing, symlink, `.codex/` and `AGENTS.md` handling, the three scan copies per file, the canary, `safe.bareRepository`, the `origin/<base>` ambiguity check and the two "local base at HEAD" refusals.

### Fixed

- `scripts/install.sh --upgrade` listed a retired extra file at its dormant path (`.claude/optional/<file>`) even when the repo had it on, at `scripts/<file>` or `.claude/agents/<file>`; it now lists the path where the file is.
- A base `.gitleaks.toml` that path-allowlists `.*\.md$` exempted the prompt, which was scanned as `prompt.md`: in high mode the removed lines of the diff, and in plan mode the whole plan, went unscanned. The prompt is now scanned under a neutral name.
- `scripts/set-models.sh` (profiles extra) warned about `effortLevel` in `~/.claude/settings.json` whenever the key appeared anywhere, including per-model `modelSettings` entries. It now warns only on a top-level `effortLevel` when no `modelSettings` entry sets an Opus model's effort.
- An upgrade could move an agent's model or effort without a conflict: a seat equal to the old kit's default took the new default in a clean three-way merge. `.claude/kit-upgrade.md` now lists every agent's seat from before the upgrade (an unparsable one as "(unreadable)"); the merge session puts back any seat the merge moved, then re-applies your recorded profile.

### Upgrade notes

- Codex now receives the diff only (20 lines of context), not a copy of the repository. New untracked files go as added-file diffs; binaries are named only.
- `.gitleaksignore`, path allowlists and inline markers do not apply to the Codex scan. To silence a false positive, use a `regexes` or `stopwords` allowlist in the base branch's `.gitleaks.toml`.
- The canary is gone, so a base `.gitleaks.toml` with only custom rules works again; this reverses the 1.7 note. A config gitleaks cannot load (for example a relative `[extend] path`) still refuses the run, with exit 5.
- `high <ref>` and `release <ref>` accept any ref; the gitleaks config, checklist and conventions always come from the merge-base of the base branch and `HEAD`.
- Reviewing uncommitted work on a local base with no remote is no longer refused (the committed local base is trusted; see the blind spots in `docs/rollout.md`).
- A plan path behind a symlinked directory exits 5 (git cannot clear it), not 2. A plan named like a secrets file is no longer refused by name when it is a `*.md` file; the agent's guard still denies those names.
- A tailored `codex-review.sh`: take the kit's copy and re-apply your change. The run refuses until the upgrade is on the base branch, as before.
- Release reviews no longer use Astra; nothing to change unless you pinned it.
- `stop-warning` and `stuck-detect.sh` are retired, not deleted: an upgrade lists `scripts/check-stamp.sh` and `scripts/stuck-detect.sh` (or their `.claude/optional/` copies, when the extra was off) as retired, leaves the files where they are, and leaves a tailored `.claude/settings.json` alone. An untailored `scripts/check.sh` is replaced, and a clean three-way merge of a tailored one drops the stamp lines and the `stuck-detect.sh` line, because they are gone from the kit's copy. After that a `Stop` hook you kept goes silent by its own design (it stays silent while `scripts/check.sh` does not run `scripts/check-stamp.sh record`), which is harmless. You choose one of two ways:
  - Keep them as your own: keep `scripts/check-stamp.sh`, the `Stop` hook and the two stamp lines in `check.sh` (`t=$(bash scripts/check-stamp.sh tree 2>/dev/null)` before `lint`, `[[ $rc -eq 0 && -n "$t" ]] && bash scripts/check-stamp.sh record "$t"` after `doctor`); for the counter, keep `scripts/stuck-detect.sh` and `[[ -z "${KIT_STUCK_INNER:-}" && -f scripts/stuck-detect.sh ]] && exec bash scripts/stuck-detect.sh "$@"` right after the `cd`. Nothing else in the kit knows about them.
  - Remove them: delete `scripts/check-stamp.sh` and `scripts/stuck-detect.sh`, the `Stop` entry whose command is `"${CLAUDE_PROJECT_DIR}/scripts/check-stamp.sh" hook` in `.claude/settings.json`, and any stamp or stuck-detect line left in `check.sh`. Never delete the script and keep the hook: every turn would end with a (non-blocking) hook error.
- An untailored `.claude/settings.json` that carried the `Stop` hook (a 1.5 repo, or any repo whose `settings.json` still equals the kit's copy from the version it was installed from) is replaced by the kit's copy, which has none; `scripts/check-stamp.sh` stays on disk, unused.
- `scripts/extras.sh sync` is gone, and `extras.sh status` no longer warns about hooks or `check.sh` lines. Run `scripts/extras.sh status` after the upgrade and record the extras you use in `docs/decisions.md`.

## [1.7] — 2026-11-10

### Added

- Three-way upgrade merge. `scripts/install.sh --upgrade` writes `<file>.kit-base` beside each tailored file's `.kit`: the kit's copy at the commit the repo was installed from (`commit=` in `.claude/kit-version`), read from the kit checkout's git history. The merge session runs `git merge-file -L yours -L base -L kit <file> <file>.kit-base <file>.kit` and resolves only the hunks where both sides changed the same lines. A base is written only when its sha256 matches the manifest's hash for that file (a repo with no manifest gets one only with `--base`, taken unchecked); otherwise (no commit recorded, a commit the kit checkout does not have, a hash mismatch, an unfinished merge) the file is merged two-way and `kit-upgrade.md` says why. A `--force` run over an unfinished merge keeps the existing `.kit-base` and writes none. `check.sh doctor` counts `*.kit-base` files with the `*.kit` ones.
- `scripts/install.sh --upgrade --base <commit>` for a repo with no usable `commit=` (installed before 1.4): the kit commit it was installed from, 7 to 40 hex digits. A commit the kit checkout does not have exits 1 before anything is written; without `--upgrade` or with a malformed value it exits 2. The installer never guesses a base.
- Reviewer: for a bug fix it greps for other sites of the same bug class (each fixed or named out of scope; a partial fix is a Spec finding), and answers the blueprint's **Risks to probe** by name in a new `### Risks probed` section. Planner: the blueprint lists **Risks to probe** (after Tests), 3 to 5 ways the change could be wrong.
- `docs/conventions.md`: a **Known agent failure modes** section (unrun checks reported as passed, hidden exit codes, `git add -A`, branch and ahead/behind before committing, pattern `pkill`, scratch output in a removable worktree) and a Definition-of-done line: a deploy is done when a post-deploy check against production passes.
- `docs/rollout.md`, codex: a Codex report from another transport is saved as `docs/reviews/<date>-<time>-<sha>-codex.md` starting with `## Codex review:`, and `scripts/verify-review.sh <file>` checks it.

### Security

- `scripts/install.sh` no longer copies text from the target's `.claude/kit-manifest` and `.claude/kit-version` into `kit-upgrade.md` or its output unchecked: a `retired` path is listed only if it is made of letters, digits and `._/@+-` (the rest are counted in one line), and `version=` and `upgraded_from=` must be digits and dots, else `unknown`. `commit=` must be 7 to 40 hex digits before it reaches git, so a value such as `--output=/x` is not read as an option.

### Fixed

- `scripts/extras.sh` owns a hook only when its command is exactly the one the kit writes (`"${CLAUDE_PROJECT_DIR}/scripts/check-stamp.sh" hook`), under the event the kit writes it to. Before, any hook whose command merely mentioned `scripts/check-stamp.sh` counted as the kit's: `off stop-warning` deleted it, and `on stop-warning` skipped adding the kit's own.
- `scripts/extras.sh on` and `off` check that the file being moved, not only its destination, resolves inside the repo, and `sync` checks both ends of each move; a symlinked `.claude/optional/` or `scripts/` leading outside the repo is refused and names the path.
- `scripts/codex-review.sh` runs gitleaks from inside each scanned directory, on `.`, so the paths it matches are relative. A `.gitleaksignore` fingerprint (`src/a.txt:github-pat:1`) and a `^`-anchored path allowlist in the base's config now match a file the change leaves alone; before, gitleaks saw absolute paths under the temporary directory, so they never matched and the run was refused. The change under review still gets no exemption. The same relative paths end the blind spot for a `TMPDIR` under a default-allowlisted directory such as `node_modules/`.
- `scripts/codex-review.sh` scans a canary first: a token generated at run time, in a scratch directory, with the same flags and the base's config. If the scan does not report exactly that token, the run is refused (exit 5, "the secret scan is not working here"), for example when the base's config cannot be loaded or exempts it. A base config with a relative `[extend] path` is still refused, now by this check.
- `scripts/codex-review.sh` starts Codex with `safe.bareRepository=explicit` (appended to any `GIT_CONFIG_COUNT` entries in the environment), so Codex's own git does not discover a tracked `config`, `HEAD`, `objects/` and `refs/` as a bare repository. Not verified with the real Codex CLI.
- The 1.5 note overstated the lint hook: it passes the last 40 lines of lint output (printable ASCII, 300 characters a line) so Claude can fix what lint found; the Stop warning and the review-saved message carry counts and at most three names.
- `verify-review.sh` stopped with a Python traceback and no `### Verification` block when a finding cited a path containing a NUL byte. Such a citation is now `unverified — path outside the repository`, and control characters in a cited path print as `?`.

### Upgrade notes

- Repos installed before 1.4 (no manifest, no `commit=`): pass `--base <kit commit you installed from>` to `--upgrade` to get `.kit-base` files; without it those files are merged two-way as before.
- The merge session now finds `*.kit-base` files too (`git ls-files -co --exclude-standard '*.kit' '*.kit-base'`) and deletes them with the `.kit`; an unfinished merge with a leftover `.kit-base` blocks the next `--upgrade` without `--force`, like a `.kit`.
- Codex review: the secret scan now proves it works by finding a canary GitHub token first, so a base `.gitleaks.toml` with only custom rules (no `useDefault`, no GitHub-token rule) refuses every run (exit 5); add `[extend] useDefault = true` or a GitHub-token rule.
- Tailored `docs/conventions.md`, `planner.md` and `reviewer.md`: merge the new section and lines; a `.kit-base` makes this a three-way merge.
- A Stop hook whose command you edited by hand is no longer treated as the kit's: `extras.sh status` warns and `on stop-warning` adds the kit's own.
- A `.gitleaksignore` or `^`-anchored allowlist in the base branch's gitleaks config now applies to the Codex review; a fingerprint written for an absolute path under the temporary directory no longer matches. Fingerprints are `path:rule:line` with `path` relative to the repo root.

## [1.6] — 2026-11-10

### Added

- Core and extras. A fresh install is the core process; five opt-in extras are off until you switch them on with `scripts/extras.sh on <name>`: `profiles`, `codex`, `stop-warning`, `verify-review`, `metrics`. An extra is its files: dormant in `.claude/optional/`, active at `.claude/agents/<file>.md` or `scripts/<file>.sh`. `scripts/extras.sh status|on|off|sync` moves the files and adds or removes only the kit's own hook entry in `.claude/settings.json`; `status` warns about a half-enabled extra, a hook left behind, Codex without its CLI and `CODEX_API_KEY` in a workflow. Core scripts call an extra's script only when it is active.
- `scripts/review-stats.sh` (metrics extra): the review-log counts that `check.sh doctor` used to print always.
- `scripts/stuck-detect.sh` (profiles extra): `scripts/check.sh` prints `same failure N times: <args>` after three identical failures (durations, times and addresses ignored), the writer's first stop rule. State is kept as hashes only; with the extra off `check.sh` keeps no state.
- `scripts/codex-review.sh plan <file>` (codex extra): Codex reviews the planner's blueprint, sending only the plan text under the same gitleaks scan and tooling checks, before your question round. Saved as `*-codex-plan.md`; the codex-reviewer's Bash guard allows `plan <file>` for a relative `*.md` path inside the repo; the script refuses git-ignored paths and secrets-file names.
- `check.sh doctor` warns when `reviewer.md` and `writer.md` use the same `model:`.
- `scripts/set-models.sh` refuses to overwrite a seat that is none of the profiles' values for its role; `--force` overrides.
- The writer writes each test first and shows it failing, and ends its report with `Not verified:`; the reviewer reads that line.
- `docs/rollout.md` has a core Risk tiers section and one Extras section per extra.
- `HOW-TO-USE.md`: an Extras table, and a paragraph on handing work to another agent or person.
- README: "What makes it different" and "Core and extras".

### Changed

- Profiles now keep the model that wrote the code from reviewing it. lite: sonnet/high planner and writer, opus/medium reviewer, opus/high auditor. standard: opus/high planner, sonnet/high writer, opus/high reviewer, opus/xhigh auditor (the writer was opus/medium). max: opus/high planner, opus/medium writer, fable/high reviewer and auditor (Fable was the planner).
- The writer ladder raises effort only and never passes Agent `model`: lite and standard go sonnet/high, sonnet/xhigh, stop; max goes opus/medium, opus/high, opus/xhigh, stop. The High risk tier changes only the reviewer's effort. The `CLAUDE.md` Workflow is about ten lines; tiers, ladder and per-extra rules moved to `docs/rollout.md`.
- `scripts/check-stamp.sh` (stop-warning extra) fingerprints the working tree from `git ls-files -s` and `git status` and hashes changed files itself: nothing is written to `.git/objects` or the index, `docs/reviews/` and untracked files over 1 MiB are left out, and a commit of unchecked changes still warns. The stamp is `kit/check-passed.json` (the 1.5 `kit/check-passed` is ignored and deleted by the next record); the command line is unchanged.
- `scripts/check-stamp.sh`, `scripts/verify-review.sh` and `scripts/set-models.sh` live in `.claude/optional/` until their extra is on. `scripts/set-models.sh` also warns about Claude Code older than 2.1.292, `effortLevel` in `~/.claude/settings.json` and Fable billing (moved from `doctor`); `--cross` is gone.
- `check.sh doctor` is shorter: review stats need the metrics extra, and the checks for the stop-warning stamp lines, Codex and `CODEX_API_KEY` are part of `extras.sh status`, which `doctor` shows.
- `scripts/install.sh` finds an extra's active files through `active_path` (this replaces the codex-reviewer alias), updates them in place, never re-adds one you deleted, and finishes with the kit's `extras.sh sync`.
- Review reports from the Codex plan review and `*-codex-plan.md` are counted with Codex reports.
- `codex-review.sh plan <file>` takes only a `*.md` file that is not git-ignored and not a secrets file (`.env`, `*.pem`, `*.p12`, SSH keys); the guard checks the same name rules.
- `verify-review.sh` prefers `origin/<base>` over a local base branch and never resolves a short citation to a changed symlink that leaves the repo.
- `scripts/extras.sh` acts on the repo it sits in (`KIT_EXTRAS_REPO` selects another); `CLAUDE_PROJECT_DIR`, which belongs to hooks, is ignored.
- The security auditor fails closed: an unreproduced Critical or High finding still blocks the release until the owner rules on it on the saved report (fix, park with an open-item ID, or accept with a stated limit).
- The High risk tier sets reviewer effort to `xhigh`, or `high` when the reviewer runs on Fable (max): Fable lost about 1.8 points of bug-finding from `high` to `low`.

### Removed

- `handoff.md` and `docs/glossary.md` are no longer installed. The session-start and session-end ritual, the handoff freshness warning in `doctor` and the glossary pointers are gone.
- `scripts/set-models.sh --cross`; use `scripts/extras.sh on codex`.

### Fixed

- Every inline Python the kit runs (hooks, the installer, `extras.sh`, `set-models.sh`, the Codex guard) now runs as `python3 -I`, so a `json.py` or `re.py` in the working directory is no longer imported. Before, a repo holding such a file could run code from the Stop and SubagentStop hooks and the installer, and could switch off the codex-reviewer's Bash guard. `tests/consistency.bats` fails on a `python3` or `python3.N` call that lacks `-I`, takes its script from a redirect or heredoc without `-`, or puts its options on a continuation line.
- `codex-review.sh` exports the review tree with every configured filter driver's smudge off (git-crypt, transcrypt, LFS), so Codex gets files as stored in git instead of decrypted content; an untracked file behind a filter driver is named in the report and not sent.
- `codex-review.sh` gives the change under review no exemption from the secret scan: the prompt and every changed or untracked file (not only untracked ones) are scanned with gitleaks' own `--ignore-gitleaks-allow`, at their own path and as a copy under a bare number that no path allowlist matches. A `-diff` or `binary` attribute, a nested `gitleaks:gitleaks:allowallow` marker (which survived the earlier marker-stripped copy) and a path that `.gitleaks.toml` or gitleaks' defaults allowlist (`package-lock.json`, `*.svg`, `go.sum`, `node_modules/`) can no longer hide a credential in the change. A refusal names the file behind each numbered scan copy.
- `codex-review.sh plan <file>` refuses a path through a symlinked directory and a path when `git check-ignore` gives no clear answer, so a git-ignored file cannot be reached through a link.
- `codex-review.sh`'s secret scan copies are written after a newline, because gitleaks skips content whose first bytes look like a known binary format (`%PDF`, `MZ`, SQLite, gzip): before, a prefixed credential in a changed or untracked file led by such bytes was sent. Each changed or untracked file is now also scanned as `scan/named/<n>/<file name>`, so a path-scoped rule (`nuget.config`, `.npmrc`) still fires for a file under an allowlisted directory such as `node_modules/`. The working-tree patch is applied with `apply.whitespace=nowarn`, so a user's `apply.whitespace=fix` no longer alters the review copy.
- `codex-review.sh` applies the working-tree patch from outside the review tree (`git apply --directory`), so a tracked `config`, `HEAD`, `objects/` and `refs/` can no longer make the tree a bare repository whose filter drivers run during the apply; an inherited `GIT_DIR` is cleared for it, and if git can still find any repository from the temp directory the run refuses (exit 1) instead of dropping the working-tree edits.
- The review boundary now covers files that linters, formatters, tests and build execute, not only `.claude/` and `scripts/`: the lint hook runs your linters after every edit, and a linter config that is code runs on your machine. The README, `HOW-TO-USE.md`, `docs/rollout.md` and `TAILOR.md` say so.
- `codex-review.sh` trusts only commits on the base branch: `high <ref>`, `release <ref>` and the plan's merge-base must be ancestors of `origin/<base>`, or of the local base when there is no remote-tracking copy, else exit 2; a tag or branch literally named `origin/<base>` is refused as ambiguous. `release` with no ref starts from the newest tag on the base branch, and plan mode refuses a local base at HEAD as high mode does.

### Upgrade notes

- Nothing is lost: an upgrade keeps each extra as the repo had it. From 1.5, `stop-warning`, `verify-review`, `profiles` (with `stuck-detect.sh`) and `metrics` stay on and `codex` stays as it was. From 1.4, `profiles` and `metrics` come on and `stop-warning` and `verify-review` arrive off; switch them on with `scripts/extras.sh on <name>`. Run `scripts/extras.sh status` afterwards and record the result in `docs/decisions.md`.
- Switching an extra rewrites `.claude/settings.json` with 2-space indentation. An untailored copy comes back byte-identical after `on` then `off`. While a hook-bearing extra (`stop-warning`) is on, `.claude/settings.json` differs from the kit's copy, so later upgrades list it as tailored even if you never edited it, and later kit changes to it arrive as `.kit` merges. A tailored copy keeps its other entries.
- `--cross` moved: `scripts/set-models.sh <profile> --cross` is now `scripts/extras.sh on codex`.
- `handoff.md` and `docs/glossary.md` show as retired; they are not deleted and are now your own files. Delete them or keep them. Remove their lines from your `CLAUDE.md` and the glossary pointer from `.claude/agents/planner.md`.
- A tailored `scripts/check.sh`: add the line that hands the run to the stuck detector, right after the `cd`, and keep the stamp lines from 1.5. Both do nothing until their extra is on, and `extras.sh status` warns when an extra that is on lacks its line:

  ```bash
  [[ -z "${KIT_STUCK_INNER:-}" && -f scripts/stuck-detect.sh ]] && exec bash scripts/stuck-detect.sh "$@"
  ```

- A tailored `.claude/settings.json`: the `Stop` hook belongs to the stop-warning extra. If you merge by hand, keep the entry when the extra is on, then run `scripts/extras.sh sync`.
- The profile values changed (see Changed). With profiles on and untailored seats, re-apply with `scripts/set-models.sh <lite|standard|max>`: the standard writer moves to Sonnet/high only then. `set-models.sh` refuses (exit 1, nothing changed) a seat whose model/effort is none of the profiles' values for its role, so a tailored agent file stays as you set it; `--force` overrides. The reviewer and the writer now differ in every profile, and `doctor` warns when they match.
- The stop-warning stamp has a new format: expect one warning until the next `scripts/check.sh all` passes.
- A tailored `CLAUDE.md`: the Workflow section is shorter. Move your risk-tier and ladder text to `docs/rollout.md` or take the kit's version.
- Re-running an older kit's `--upgrade` over a 1.6 repo is not clean, but destroys nothing: active extra files show as tailored `.kit` files, dormant ones as retired, and 1.5's installer re-installs the dormant extras at their active paths as `new` (the extras then run, so run `scripts/extras.sh status` and switch off what you did not want).
- `codex-review.sh` (codex extra): `high <ref>`, `release <ref>` and `plan` now refuse (exit 2) a trusted ref that is not on `origin/<base>`; when your base is not the default branch, set `BASE_BRANCH` in the session environment (the guard allows no `VAR=…` prefix on the command; use the `env` block of `.claude/settings.json`). Without `origin/<base>` the local base is trusted, so anything committed on it counts.
- A changed file that holds an older `gitleaks:allow` line now refuses the run (exit 5); remove the marker or rotate the secret.
- The Codex secret scan is a best-effort guard against accidents, not a security boundary. Read the blind-spot list in `docs/rollout.md` (codex, Egress): unprefixed secrets, UTF-16 and re-encoded text, compressed or encrypted content, untouched files under gitleaks' default path exemptions, and a `TMPDIR` under a `node_modules/` or `vendor/` path (which switches the scan off). Anything Codex may not see stays out of the repo, or leave the codex extra off.
- Codex sees LFS pointers and encrypted blobs, not checked-out content; an untracked file behind a filter driver (a new LFS asset or git-crypt file) is named in the report as filtered and not sent.
- Plan paths through a symlinked directory are refused (exit 2).
- A changed or untracked file at a path that `.gitleaks.toml` or gitleaks' defaults allowlist is now scanned: a fake secret in a changed fixture or lockfile refuses the run (exit 5). Allowlist by value (`regexes`, `stopwords`), not by path. Files the change leaves alone keep the path allowlists, so a credential already committed in a lockfile or SVG is still sent.
- A tailored `scripts/check.sh`: prefer linter invocations that load no code from the tree (for markdownlint-cli2, the API options `noImport`, `noGlobs` and `optionsOverride: {fix: false}`; for lychee, `--config /dev/null`) and hand each linter its files as `./path` so a tracked file named like an option is a file name; otherwise treat those config files as part of what to review on an outside branch.
- Re-read the widened review boundary in `docs/rollout.md` (Review-only) before opening Claude Code on a branch from someone you don't fully trust.
- With the codex extra on, the first `high` run after upgrading refuses (exit 5) until the upgraded `codex-review.sh` is on the base branch, because the script differs from the base's copy.

## [1.5] — 2026-11-09

### Added

- `scripts/check-stamp.sh` and a `Stop` hook: `scripts/check.sh all` records the working tree it passed on (in `.git/kit/check-passed`, never committed), and when Claude finishes a turn after files changed since, the session shows which files. Silent when nothing changed and until `check.sh` is configured.
- `scripts/verify-review.sh`: each saved review and Codex report gets a `### Verification` block. Every Standards and Spec finding now quotes the line it cites; the script checks the quote against the file (within 3 lines, or a removed line in the diff), checks that `### Coverage` names every changed file, and lists missing sections. Issues also show as a one-line message when the report is saved.
- `.github/dependabot.yml` for the SHA-pinned actions.
- `check.sh doctor` review stats count incomplete reports and unverified quotes, and warn when `scripts/check.sh` does not run `scripts/check-stamp.sh record`.
- `DOCTOR_SKIP_PATHS` (space-separated) leaves paths out of the doctor's open-item scan, for a vendored copy of something that uses its own IDs.
- `check.sh doctor` warns when a tailored repo (no `TAILOR.md`) still has the `hashFiles('TAILOR.md')` CI gate, or when `CLAUDE_CODE_USE_BEDROCK`, `_VERTEX` or `_FOUNDRY` is set (aliases differ by provider).
- More `permissions.deny` rules: `git branch -f`, `git update-ref`, `git stash clear`, `gh pr create`, `gh pr merge`, `gh repo delete`, `gh repo edit`, `gh repo archive`, `gh repo create`, `gh repo sync`.

### Changed

- The installable files live under `template/` in the kit repository; `scripts/install.sh` copies `template/` as is and never writes into the kit, so it works from a read-only copy or one without `.git`. Installed paths are unchanged: a repo installed from 1.4 upgrades with nothing retired.
- The merge-session prompt moved to `scripts/kit-upgrade-prompt.md` in the kit (it was never installed).
- The reviewer's Output: findings name the full `path:line` with the source line quoted under it, and a new `### Coverage` section lists every changed file read (or why not).
- `check.yml`: top-level `permissions: contents: read`, concurrency with cancel-in-progress, a 20-minute timeout, actions pinned to a commit SHA with `persist-credentials: false`, gitleaks 8.30.1 downloaded and checked against its sha256 before unpacking, semgrep pinned.
- gitleaks 8.30.1 everywhere (was 8.21.2).
- `scripts/codex-review.sh` hardening: gitleaks is required (exit 3 without it; before, the scan was skipped with a warning and the diff was sent); the reviewer checklist sent to Codex comes from the base, not the change; the run refuses (exit 5) when the change edits `scripts/codex-review.sh` or `codex-reviewer.md`, or when a tracked `.env`, `*.pem`, `*.p12` or SSH key would be sent; the trusted base is `origin/<base>` when `<base>` is a branch with a remote-tracking copy (any other ref is used as given), and a local base at or ahead of HEAD is refused (exit 2); tracked and untracked symlinks and `.codex/` are removed from the review tree and listed, with names made printable; an `AGENTS.md` is named in the report header. Limitation, documented: a base `.gitleaks.toml` with a relative `[extend] path` cannot be resolved, so the run refuses as if secrets were found.
- `max` and the Astra release model are labelled experimental; `pin()` is gone from `codex-review.sh` (it only guarded constants).
- Hook messages carry counts and at most three quoted, printable-ASCII names (40 characters), never raw file names or tool output: the Stop warning, the review-saved message and the lint hook's output.
- `scripts/verify-review.sh`: coverage counts only exact paths on the `read:` line; a finding with no parsable path counts as `unparsed` (an issue); a bold label before the path is accepted; quotes under 12 non-space characters and 2 words are `quote too short`; the removed-line fallback needs the `(removed)` prefix; paths outside the repository are never opened.
- The doctor's open-item scan reads only kit-owned files (`CLAUDE.md`, `handoff.md`, `docs/*.md`, `.claude/agents/`, `.claude/optional/`), and an ID must stand alone, so `-O2` and IDs in code no longer count.
- Agents described as "Read-only" are now described as having no edit tools, with Bash limited by instruction; reviewer quotes replace secret values with `…`.
- Shell scripts formatted with shfmt and clean under shellcheck; behaviour unchanged except where Fixed says so.
- The kit repository installs itself at its root and runs its own checks (shellcheck, shfmt, markdownlint, lychee, actionlint, a bats suite, gitleaks) in CI on Linux and macOS `/bin/bash` 3.2.

### Fixed

- `scripts/codex-review.sh` stops with `codex-review: git diff failed` (exit 1) when building the diff fails, for example on a required clean filter that errors; before, it reviewed a partial diff.
- `CLAUDE.md` wrote the example open-item ID as `O1`, so `check.sh doctor` failed on any tailored repo whose `docs/open.md` had no O1. It now reads `Oxx`.
- `check.sh doctor` read codex report names with spaces as several files.
- `scripts/install.sh` made every `scripts/*.sh` in the target executable, including the target's own scripts; it now sets the mode only on files it writes (executable when the kit's copy is, and every `.sh`, so a kit copy that lost its modes still installs runnable scripts), and refuses (exit 1, before writing anything) when a destination, its `.kit` sibling or a state file resolves outside the target through a symlink, dangling or not. A second positional argument is a usage error (exit 2) instead of silently winning.
- `scripts/capture-review.sh`: two reports in the same second overwrote each other; a counter is added and no file is overwritten. When `verify-review.sh` times out or fails, the report gets `not run (timeout|error)` and the session is told.
- `check.sh lint --changed` fell back to nothing when the base branch exists only as `origin/<base>`.
- `check.sh doctor` read CRLF frontmatter only with GNU sed.

### Upgrade notes

- A tailored `scripts/check.sh`: add the two stamp lines to `run_all`, the first before `lint`, the second after `doctor`:

  ```bash
  local rc=0 t
  t=$(bash scripts/check-stamp.sh tree 2>/dev/null)
  ...
  [[ $rc -eq 0 && -n "$t" ]] && bash scripts/check-stamp.sh record "$t"
  ```

  Without them the Stop hook stays silent and `check.sh doctor` warns.
- A tailored `.claude/settings.json`: add the `Stop` hook entry (`"${CLAUDE_PROJECT_DIR}/scripts/check-stamp.sh" hook`, timeout 30).
- A tailored `.claude/agents/reviewer.md`: merge the new Output format (the quote line under each finding, `### Coverage`, the paragraph about verification). Keep the five sections `codex-review.sh` reads (from the base's copy, so an edit takes effect once it is on the base): Confidence, Checklist, Subtle violations, False positives, Output.
- A tailored `.github/workflows/check.yml`: adopt `permissions`, `concurrency`, `timeout-minutes`, the SHA-pinned checkout with `persist-credentials: false` and the gitleaks checksum step.
- `.github/dependabot.yml` arrives as new (or as `.kit` if you have one); delete it if you use another updater.
- Deleting `scripts/check-stamp.sh` but keeping the `Stop` entry in `settings.json` makes every turn end with a (non-blocking) hook error; remove both or neither.
- A tailored `.github/workflows/check.yml`: delete the "Kit not tailored yet" step and every `if: hashFiles('TAILOR.md')` line once `TAILOR.md` is gone; `doctor` warns while they remain.
- Cross-model review now needs gitleaks on the machine that runs it, and in high mode a base that is not HEAD: work on a branch, or keep `origin/<base>` fetched.
- An open-item ID used only in code comments is no longer checked by `doctor`; keep IDs in `docs/` or `CLAUDE.md`.
- A tailored `.claude/settings.json`: merge the new deny rules.
- Re-running `install.sh --upgrade` from a 1.4 kit after upgrading to 1.5 lists `scripts/check-stamp.sh`, `scripts/verify-review.sh` and `.github/dependabot.yml` as retired; they are not deleted.

## [1.4] — 2026-11-09

### Added

- Effort per role: `scripts/set-models.sh` writes `effort:` beside `model:`.
- Profile `lite` (Sonnet/high planner, writer and reviewer; Opus/high auditor) for Pro ($20) plans.
- Risk tiers (Low, Medium, High) that set the reviewer's effort, and a writer escalation ladder, both in the `CLAUDE.md` Workflow section.
- The writer's `## STUCK:` report and stop rules; `scripts/capture-review.sh` saves it as `*-stuck.md`.
- Optional cross-model review: `--cross` enables `codex-reviewer`, which relays `scripts/codex-review.sh` (Codex in a fresh copy of HEAD with no `.git`, gitleaks pre-scan of that copy and of the prompt, read-only sandbox, `timeout`). Reports are saved as `*-codex.md`.
- `scripts/install.sh --upgrade` (with `--force` for an unfinished merge) and `--dry-run`, `.claude/kit-version`, `.claude/kit-manifest`, and `.claude/kit-upgrade.md` (the merge prompt plus the classification; say "Read .claude/kit-upgrade.md").
- Doctor checks for settings that undo the effort setup (`CLAUDE_CODE_EFFORT_LEVEL`, `CLAUDE_CODE_SUBAGENT_MODEL_FORCE`, old Claude Code, `effortLevel`, `maxEffortLevel`), for Sonnet below `high`, for a missing `effort:`, for Fable billing, and for an unfinished upgrade merge. Review stats now count Codex reports and escalations separately.
- Research report and notes under `docs/research/`; README sections on cost, cross-model review, troubleshooting and upgrading.

### Changed

- Standard profile: planner opus/high, writer opus/medium (was Sonnet), reviewer opus/high, auditor opus/xhigh. The `max` profile: Fable planner and auditor, Opus writer and reviewer.
- The security auditor's Critical and High findings block a release only with a reproduction; its report records the served model.
- The reviewer's report gains a `### Run` line (tier, writer rung, requested model and effort).
- Claude Code v2.1.292 or later is required (the Agent tool's per-call `effort`).
- The installer copies only files tracked in the kit checkout (`git ls-files`), and no longer copies `README.md`, `CHANGELOG.md`, `docs/research/`, `docs/assets/` or the kit's own review log.

### Fixed

- `scripts/doctor.sh` no longer fails on binary files or on research and release documents when it looks for undeclared open-item IDs.

### Upgrade notes

- The writer is now opus/medium: re-run `scripts/set-models.sh <profile> [--cross]` after merging.
- If `.claude/settings.json` is tailored, add `codex-reviewer|writer` to the `SubagentStop` matcher (`reviewer|security-auditor|codex-reviewer|writer`).
- Merge the `CLAUDE.md` `## Workflow` text: risk tiers, cross-model review and the writer ladder.
- The reviewer's output gains a `### Run` line, and the auditor's a `Run:` line.
- A repo from before 1.4 has no manifest, so every existing kit file that differs from 1.4 arrives as `.kit` once. Then open Claude Code and say: Read .claude/kit-upgrade.md

## [1.3]

- Fixes from an adversarial audit of the kit (commit d5fe8e1, "v1.3: fixes from adversarial audit").

## [1.2]

- Claude Kit v1.2 (commit 8b33a24).
