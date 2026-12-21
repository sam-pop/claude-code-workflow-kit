# How to use the Claude Kit

## Once per machine

```bash
brew install gitleaks      # secret scan (check.sh security fails without it)
pip install semgrep        # SAST
```

On Linux, the same two tools (as in `.github/workflows/check.yml`), with the gitleaks download checked against its sha256 before it is unpacked:

```bash
curl -sSfL -o gitleaks.tgz https://github.com/gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_linux_x64.tar.gz
echo "551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb  gitleaks.tgz" | sha256sum -c -
sudo tar -xzf gitleaks.tgz -C /usr/local/bin gitleaks
pipx install semgrep==1.184.0
```

Optional: the [Codex CLI](https://learn.chatgpt.com/docs/non-interactive-mode), only if you turn on the codex extra, and the `agy` CLI (Google Antigravity), only if you turn on the antigravity extra (see Extras).

Optional companion skills: install per [that repo's README](https://github.com/mattpocock/skills) (see the bottom of this file).

## Per repo: install and tailor (about 30 minutes)

1. **Install.**

   ```bash
   /path/to/claude-code-workflow-kit/scripts/install.sh /path/to/your-repo
   ```

   Nothing is overwritten. Where a file already existed, the kit's version lands beside it as `*.kit` to merge by hand. The install also writes `.claude/kit-version` and `.claude/kit-manifest` (commit both); they are what lets `--upgrade` later tell an untouched file from a tailored one.

   **Review-only** (other people commit to the repo): install into a separate review workspace instead, never into their repo. Hooks run shell commands on your machine, including your linters and the config files they load, and a PR could change them. `TAILOR.md` sets this up. On a shared repo with outside contributors, review a branch's changes to `.claude/`, `scripts/` and every file your hooks, linters, formatters, tests or build execute before opening Claude Code on it.

2. **Tailor.** Open Claude Code in the repo and say:
   > Read TAILOR.md and tailor the kit to this repo.

   It explores the repo, asks one round of questions with recommended answers, fills placeholders, wires `check.sh` to the real commands, deletes what doesn't apply, runs `scripts/check.sh all` and pastes the output. Until `check.sh` is configured, every check fails on purpose, so nobody can report a pass that never ran.

3. **Review and commit.** Read `CLAUDE.md`, `AGENTS.md` (the short pointer Codex and Antigravity read), `docs/conventions.md` and the agent files as a stranger would. Commit. The report's **Follow-ups** list the lint rules still to write; schedule them like any other task.

## Extras

A fresh install is the core: the process, the agents, `scripts/check.sh`, the lint hook and the review capture hook. Everything below is off until you switch it on, and `docs/rollout.md` (Extras) has one section per extra. Start with none for the first two weeks, then add one when you can say what it should fix.

```bash
scripts/extras.sh status        # which are on; warn: lines for anything half-enabled
scripts/extras.sh on <name>     # or: off <name>
```

Record each choice in `docs/decisions.md`. An upgrade keeps each extra as your repo had it.

| Extra | Adds | Cost or egress | Switch on |
|---|---|---|---|
| `profiles` | Model and effort per agent (lite, standard or max), risk-scaled review effort, the writer ladder. Needs Claude Code v2.1.292 or later. | Model spend follows the profile; `max` bills Fable credits on Pro and standard Team plans, and `claude -p` does so without asking (set a cap in `/usage-credits`) | `scripts/extras.sh on profiles`, then `scripts/set-models.sh <lite\|standard\|max>` |
| `codex` | A Codex second opinion through the cross-review seat: on the planner's blueprint, on High-risk diffs and before a release. Never blocks. | Sends the plan text, or the diff with 20 lines of context (no repository files), to OpenAI; on client work get the client's OK first. Needs gitleaks and refuses when the change edits the seat, an adapter or the relay. Takes its trusted config only from the base branch (set `BASE_BRANCH` for another, in the session environment, e.g. the `env` block of `.claude/settings.json`); filtered files leave as stored. Not available on Review-only. | `scripts/extras.sh on codex` |
| `antigravity` | An Antigravity (`agy`) second opinion through the same seat: the fallback when Codex is out of quota, or both on High (`CROSS_REVIEW_MODE`, `CROSS_REVIEW_HIGH_BOTH_UNTIL`). Never blocks. When no provider can review, the run exits 6 and saves a cross review owed record. | Sends the plan text, or the diff with 20 lines of context (no repository files), to Google; on client work get the client's OK first. Needs the `agy` CLI signed in once, and gitleaks. Not available on Review-only. | `scripts/extras.sh on antigravity` |
| `claude` | A headless Claude seat, the last fallback when Codex and Antigravity cannot review; read-only tools, run from an empty directory. With it on, a run is owed only when all three fail. | Model spend on your Claude plan (`CROSS_REVIEW_CLAUDE_MODEL`, default `opus`, the newest Opus); nothing leaves for another provider | `scripts/extras.sh on claude` |
| `verify-review` | A `### Verification` block on each saved review | None | `scripts/extras.sh on verify-review` |
| `metrics` | Review-log counts and the agreement rate in `check.sh doctor` | None | `scripts/extras.sh on metrics` |
| `roadmap` | A GitHub project board, labels and milestones for planning from issues, or a backlog document adopted into issues. Needs `gh` signed in with the `project` scope. | Calls GitHub through `gh`; every write is a dry run unless you pass `--apply` | `scripts/extras.sh on roadmap`, then `scripts/roadmap/roadmap.sh init` |

The profile table (model/effort per agent) and the reasons for it: `docs/rollout.md`, Extras, profiles, and [the research report](https://github.com/sam-pop/claude-code-workflow-kit/blob/main/docs/research/coding-agent-model-effort-combos.md). With **metrics**, spend two weeks logging your current cost and minutes per merged change first, so the kit has a baseline to beat; the kill criteria are in `docs/rollout.md`, metrics.

### Roadmap module

With the **roadmap** extra on, GitHub issues and a project board hold the backlog. The module's own guide, with every config key and exit code, is `scripts/roadmap/README.md`; the rules agents follow are in `docs/rollout.md`, Extras, roadmap. Every GitHub write is a dry run until you add `--apply`.

```bash
scripts/extras.sh on roadmap
scripts/roadmap/roadmap.sh init                       # copies project.config.yml, docs/ROADMAP.md, docs/RULES.md, .github/pull_request_template.md
scripts/roadmap/roadmap.sh check --offline            # after you fill in project.config.yml
gh auth refresh -s project                            # the board needs the project scope
```

- **New repo: bootstrap.** `scripts/roadmap/roadmap.sh bootstrap` shows what it would create; `bootstrap --apply` creates the labels, milestones and a board linked to the repo, with Priority, Effort and Workstream fields. A second `--apply` changes nothing. It ends with a list of steps only you can do and exits 3 while any remain.
- **Existing backlog: adopt.** `roadmap.sh adopt extract docs/TODO.md` reads the file with a model (the text leaves for the model vendor; not for files with secrets) and writes a plan and `import.json` into `data_dir`. Read the plan and edit `import.json`, then `adopt import --apply` creates one issue per entry on the board, and `adopt freeze docs/TODO.md --apply` marks the file as frozen with a link to each issue. Rerunning any step changes nothing.
- **Merge.** `scripts/roadmap/merge-when-green.sh <pr> <sha-prefix>` shows the checks; add `--apply` to wait for them and merge. It merges only the head you named, and only when the same checks have passed on two polls in a row (a pull request with no checks never merges; skipped checks count as passed). Agents are denied it, the dry run included, as a guard against accidents, not attacks: you run it. Make the checks that matter required in branch protection.
- **Releases.** Every pull request body opens with a `Prod check:` line; before a release, `scripts/roadmap/release-prod-checks.sh <last fully verified release>` lists each one and exits 1 on a missing, invalid or unmapped entry (`docs/RULES.md`, Prod checks ride the release).
- **Sessions.** One issue per session; the session's last report opens with 🏁. A core hook, `scripts/session-drift-hook.sh` (registered in `settings.json`, silent while roadmap is off), adds one line of context when the branch's issue is closed or the session is older than `SESSION_MAX_HOURS` (default 12).
- **Clean up.** `scripts/roadmap/cleanup.sh` shows the worktrees and local branches whose work has landed; `--apply` removes them. Agents are denied `--apply` (the dry run is allowed). Before anything is removed, an untracked `docs/reviews/*.md` in a worktree is copied to the main checkout (never over an existing file), and the worktree is kept.
- **By hand, once.** In the board's settings, rename Status Todo to Triage and add Next, In progress, In review, Blocked and Parked; on its Workflows page, set up auto-add (filter `is:issue is:open`) and the Status workflows. The module never changes a Status option, so these stay yours. `bootstrap` prints the exact list; `roadmap.sh check` exits 0 when none remain.

## Daily

| You want | Say |
|---|---|
| A small fix (1–2 files) | "Fix X, run check.sh all, then the reviewer agent." |
| A larger change | "Run the planner on X." Answer its questions (reply "yes" to accept all recommendations). "Now the writer, then the reviewer, and show me the findings." |
| To understand code first | "Explore how X works." (built-in Explore agent) |
| A Review-only PR | In the review workspace: "Review PR #42 in <repo>." |
| A High-risk change (auth, money, personal data, secrets, migrations, `.claude/` `scripts/` CI) | "Run the planner, the writer, then the reviewer at the High tier (see `docs/rollout.md`, Risk tiers)." If the codex or antigravity extra is on, add: "then the cross-reviewer; on Low or Medium it replaces the reviewer (`docs/rollout.md`, Review seats)." |
| A re-check after a fix round | "Run the cross-reviewer in delta mode from <reviewed sha> to <fixed sha>, then decide by the delta rule (`docs/rollout.md`, Review seats) and update the Review record." (a provider extra on) |
| A release (Shared, Review-only) | "Run the cross-reviewer in release mode (if a provider is on), then the security auditor, and write the report to docs/security.md." After the audit, fill in the `served:` model from `/tasks`. |
| To start a board for a new repo | "Run scripts/roadmap/roadmap.sh bootstrap, show me the output, then apply it when I say go." (roadmap extra) |
| To move an old TODO file into issues | "Run roadmap.sh adopt extract on docs/TODO.md and show me the plan." Review `import.json`, then "import it with --apply, then freeze the file." (roadmap extra) |
| To work an issue | "Work on issue #42." The agent follows the roadmap protocol (`docs/rollout.md`, Extras, roadmap). (roadmap extra) |
| To merge a reviewed pull request | You run `scripts/roadmap/merge-when-green.sh <pr> <sha> --apply`; agents are denied it. (roadmap extra) |
| To decide an open item | "O7 is decided: <decision>. Record it." |

What comes back:

- **Writer:** files, tests and the bug each catches, each check's exit code with the last lines of its output pasted, and **Defaults I picked**, which are decisions nobody made. Read that list.
- **Reviewer:** a re-run of the checks compared against the writer's claims, then Standards and Spec findings with confidence numbers, a **Risks probed** section answering the blueprint's risks to probe, and a **Considered, below threshold** list so you can see what it held back.

Agents run one at a time in the foreground; the kit turns off fork mode so Claude waits for each.

**Handing work to another agent or person.** When you switch agents mid-task, write a brief status note: where things stand, what's next, and which open items block it. Point the next agent at it plus `docs/decisions.md` and `docs/open.md`. Keep secrets and private plans out of it.

## After every review

Reports save themselves to `docs/reviews/` of the worktree that has the reviewed branch checked out (from the report's first line, `— branch <branch> — commit <sha>`; `<sha>` in the name is the reviewed commit; a report saved in another worktree is announced in the session with its path; with verify-review on, the hook verifies only reports in the session's checkout: check the others by hand; running `scripts/verify-review.sh` inside that worktree runs the worktree's own code with your permissions, so do it only after checking its `scripts/` and `.git`): `-review.md`, `-security.md`, `-codex.md`, `-antigravity.md` and `-cross.md` (plus `-codex-plan.md`, `-antigravity-plan.md` and `-cross-plan.md` for plan reviews) for the second opinion, `-owed.md` when no provider could review (the cross review is owed: run it again after the reset time in the record), and `-stuck.md` when a writer hit a stop rule and the ladder took over. Fill in `served:` on audit reports from `/tasks`. Mark each finding in the saved file: tick when fixed; `dismissed: <reason>` when it isn't real (same wording each time); or add an O-id when deferred. If reviews run but no worktree's folder gains a report, the capture hook is broken: fix that before trusting any metric (the lead's folder stays empty by design when the reviewed work is in another worktree; the session says where the report went). Commit the report with its branch before you remove the worktree: `git worktree remove --force` deletes untracked reports, and a plain `git worktree remove` deletes git-ignored ones without asking.

With the verify-review extra on, each review and cross-review report saved in the session's checkout ends with a `### Verification` block written by `scripts/verify-review.sh` (one saved in another worktree says `not run (other worktree)`). Read it before the findings: an `unverified` quote means the reviewer cited text that is not at that line (check that finding first, it may describe code that is not there); files listed after `not in ### Coverage` were changed but not read; `status: incomplete` names the missing sections. When any of these is off, the session also shows a one-line summary as the report is saved.

## Upgrading the kit

When the kit has a new version, from the kit repo:

```bash
scripts/install.sh --upgrade --dry-run /path/to/your-repo   # shows the classification, writes nothing
scripts/install.sh --upgrade /path/to/your-repo
```

Each kit file ends up in one class: **replaced** (you never touched it: updated in place), **current** (already matches), **tailored** (you changed it: the kit's version lands beside it as `*.kit`, and the kit's copy from the version you installed as `*.kit-base` when it can be read from the kit's git history), **tailored (kit unchanged)** (you changed it, the kit did not: kept, no `.kit`), **new** (installed), **skipped** (you deleted it earlier: not re-added), **retired** (no longer in the kit: listed, never deleted), or **never re-added** (`TAILOR.md`, `HOW-TO-USE.md`). A repo from before 1.4 has no manifest, so every existing file that differs from the kit becomes `*.kit` once; the manifest is written at the end and later upgrades are quiet.

Then open Claude Code in the repo and say: **Read .claude/kit-upgrade.md**. That file holds the merge prompt, the classification and the CHANGELOG sections since your version. The session merges each `*.kit`, re-applies your model profile and extras, runs the checks, records the upgrade and deletes the file. The session merges a file that has a `*.kit-base` three-way (`git merge-file`), so only lines you and the kit both changed are conflicts; without one it merges two-way, and `.claude/kit-upgrade.md` says why. A repo from before 1.4 can pass `--base <kit commit you installed from>` to `--upgrade` to get the `*.kit-base` files; with no manifest that copy is taken without a hash check, so name the right commit. `scripts/check.sh doctor` warns about unmerged `*.kit` and `*.kit-base` files and while `.claude/kit-upgrade.md` is present. `--upgrade` refuses to run while a previous merge is unfinished (`.claude/kit-upgrade.md`, a `.kit` or a `.kit-base` file still present); `--force` runs it anyway, keeps files with a `.kit` sibling as tailored, keeps the earlier starting version and the earlier `.kit-base` files, and writes no new `.kit-base` (it would equal the `.kit`).

## Monthly, ten minutes

- `scripts/check.sh doctor`: fails on a bloated `CLAUDE.md`, leftover kit placeholders, unconfigured checks, orphan O-ids, or more than 15 open items; warns on overdue items and a symlinked `node_modules`; with the metrics extra on, prints the agreement rate and recurring dismissals.
- A finding recurring 3+ times becomes a lint rule, and its conventions row becomes **mechanical**. A dismissal recurring 2+ times goes into the reviewer's false-positives list.
- With metrics on, note once a month: cost per merged change, agreement rate, escaped defects (flagged / silent / outside scope), verification honesty.
- `scripts/install.sh --upgrade --dry-run /path/to/repo` from the kit to see what changed in the kit; push your improvements back to the kit.

## What you own

- **Pushes and merges.** The kit's deny rules stop agents from pushing, resetting, cleaning, moving branches (`git branch -f`, `git update-ref`), and from `gh pr create`, `gh pr merge`, `gh repo create`, `gh repo sync`, `gh repo edit`, `gh repo archive` and `gh repo delete`. They prevent accidents but aren't a sandbox: a reworded command can slip past them.
- **Open items** and **accepted risks** (a Critical or High security finding you choose not to fix goes in `docs/decisions.md` with a date and reason).
- **The reviewer's two lists.** Add what you have corrected twice; prune quarterly.

## Companion skills (optional)

[mattpocock/skills](https://github.com/mattpocock/skills) installs per its README. The kit works without it. Worth knowing:

| Skill | When |
|---|---|
| `/grill-me` | Before a change you haven't fully thought through. Same question format the planner uses. |
| `/retro` | After a session that went badly. Proposes fixes to the environment (a check, a pointer) rather than the prompt. |
| `/to-questionnaire` | An open item a non-technical owner must decide. |
| `/handoff` | Handing a session to someone else. |
| `/wizard` | A setup step only a human can do (CI secrets, a vendor dashboard). |

Full detail on tiers, cadence and metrics: `docs/rollout.md`.
