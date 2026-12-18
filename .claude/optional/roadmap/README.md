# Roadmap module

Plans work from GitHub issues: a project board, labels and milestones for a new repo, or an existing backlog document adopted into issues. It is the `roadmap` extra: dormant in `.claude/optional/roadmap/`, active at `scripts/roadmap/` after `scripts/extras.sh on roadmap`. The protocol the agents and people follow while it is on is in `docs/rollout.md`, Extras, roadmap.

What it does:

- `roadmap.sh init` copies a config and two documents into the repo.
- `roadmap.sh bootstrap` creates the labels, milestones and board a new repo needs.
- `roadmap.sh adopt` turns a TODO file into one issue per entry, then marks the file as frozen.
- `merge-when-green.sh` merges one pull request when every check on its exact head has passed.
- `cleanup.sh` removes worktrees and local branches whose work has landed.
- `release-prod-checks.sh` lists the `Prod check:` line of every pull request a release ships, and exits 1 on an unmapped commit, a failed `gh` call or a missing or invalid line.

Every GitHub write is a dry run unless you pass `--apply`. Nothing here changes or deletes a board field that already exists.

## Setup

1. `scripts/extras.sh on roadmap`.
2. `scripts/roadmap/roadmap.sh init` writes `project.config.yml` at the repo root, `docs/ROADMAP.md` and `docs/RULES.md`. It never overwrites a file that exists. Each file is a seed with `{{PLACEHOLDERS}}`; once copied, it is yours.
3. Fill in `project.config.yml` (the reference is below), then `scripts/roadmap/roadmap.sh check --offline`. It prints the line of each problem and exits 2 while the file is invalid.
4. Fill in `docs/ROADMAP.md` and `docs/RULES.md` and commit them with the config. The agents read them; they are the written rules for priorities, intake and merges.
5. Sign in to GitHub: `gh auth login`, then `gh auth refresh -s project`. The `project` scope is needed for the board; without it a command stops with exit 1 and prints that line.

Needs python3 3.8 or later. `gh` is needed for every command but `init`, `get`, `check --offline`, `adopt extract` and `adopt freeze`; `cleanup.sh` needs only git, and python3 as well when `project.config.yml` exists. The model CLI is needed only for `adopt extract`.

The config file is a small subset of YAML, read by the module itself with no library. It fails closed: a tab, an anchor, a tag, a `[flow]` or `{flow}` value, a value spread over several lines, a duplicate or unknown key, a leftover `{{` and `---` are errors, each reported as `project.config.yml:<line>`. A word such as `yes` or `on` is plain text, never a boolean: a key that wants a number or a flag and gets `yes` is an error. Quote a value that holds a colon followed by a space, or that starts with `*` or `&`. The keys `conductor`, `auto_merge`, `quota` and `workspaces` are reserved for a later version and are errors now.

## Config reference

| Key | Default | Meaning |
|---|---|---|
| `version` | required | Always `1`. |
| `repo` | required | `owner/name` of the GitHub repo. |
| `base_branch` | `main` | The branch work merges into; `cleanup.sh` reads it. |
| `board.owner` | required | The GitHub user or organization that owns the board. |
| `board.number` | `0` | The board's number. `0` finds the board by `board.title` under `board.owner`, or creates it. |
| `board.title` | required | The board's title. |
| `milestones` | none | A list of `title` (required, unique), `description` and `due` (`YYYY-MM-DD`), in the order they are worked. |
| `areas` | none | A list of `name` (required, unique, no spaces) and `description`; each becomes an `area:<name>` label. |
| `risk_tiers.high`, `risk_tiers.medium` | none | Lists of path patterns inside the repo (no leading `/`, no `..`). A change touching a high pattern is a High-risk change. Read by the agents, not by a script. |
| `wip_cap` | `3` | The most pieces of work in progress at once; at least 1. Read by the agents. |
| `active_hours.timezone`, `.start`, `.end`, `.days` | `UTC`, `09:00`, `18:00`, `mon` to `fri` | When work may start. Checked for form only; nothing acts on it yet. |
| `data_dir` | required | Where the module keeps its plans and state. A relative path starts at the main checkout of the repo, so every worktree uses the same directory. It must be outside the repo or git-ignored, and `~` is not expanded. |
| `notifications.prefix`, `.events`, `.channel` | empty, none, `none` | Checked for form only; nothing sends notifications yet. |
| `fixtures.theme` | empty | A naming theme for fixtures and sample data, for example `pirates`. Read by the agents. |
| `adopt.label_map` | none | A table of labels a document uses mapped to labels the repo has (`bug: bug`). `bug: ""` (an empty quoted value) drops the label; a bare `bug:` is not a value and is an error. |
| `adopt.extract_model` | `haiku` | The model alias or name `adopt extract` asks. |
| `cleanup.regenerable` | none | Ignored folders your tools rebuild, which `cleanup.sh` may delete with an idle, merged worktree, in addition to its built-in list. |

`roadmap.sh get <key>` prints one value (a dotted key such as `board.owner`; a list prints one item per line); the other scripts use it.

## Bootstrap a new repo

`roadmap.sh bootstrap` reads GitHub and prints what it would create, one line per label, milestone, board, repo link and field. It writes nothing. `bootstrap --apply` does:

- the labels `P0` to `P3`, `triage`, `needs-owner`, `blocked`, `discovered`, `parked`, `tech-debt`, `lesson` and one `area:<name>` per area;
- one milestone per config entry;
- the board (found by number or title, else created), linked to the repo;
- the Priority (P0 to P3), Effort (S, M, L) and Workstream (text) fields.

A label, milestone or field that exists is compared, not changed: a different color or description is listed as `differs` and left alone. A second `--apply` makes no write. The state is saved in `<data_dir>/state.json` after every step; a run that stops partway is finished by running it again. Only one `--apply` runs at a time (`<data_dir>/.lock`; if no run is going, delete that file).

`roadmap.sh check` (without `--offline`) is the read-only form: it lists what bootstrap would still create and exits 3 while anything is missing or a manual step remains.

### The Status field stays yours

A new board gets a Status field with Todo, In Progress and Done. GitHub's API can only replace a field's whole option list, which orphans the status of every card already set, so the module never creates, renames, reorders or deletes Status options, nor the options of any field that exists. It reads them and prints what to do by hand. Status names match without regard to case.

Bootstrap ends with a list of steps only a person can do, and exits 3 while any remain:

- **Status options.** Rename Todo to Triage, then add Next, In progress, In review, Blocked, Done (kept) and Parked. Rename and add them in the board's settings, under the Status field.
- **Priority, Effort or Workstream.** If the board already had one of these with another type, or without an option, rename or delete it there, or add the option, then run `bootstrap --apply` again.
- **Workflows.** The API can read whether a workflow exists and is enabled, but cannot create or change one. On the board's Workflows page: "Auto-add to project" for this repo with the filter `is:issue is:open` (so pull requests never become cards), "Item added to project" setting Status to Triage, "Item closed" setting Status to Done, and "Pull request merged" setting Status to Done. A missing or disabled workflow is listed; the settings inside each cannot be read, so confirm them once by eye.

When every step is done, run `check` again: it exits 0.

## Adopt a backlog document

Three steps turn a TODO or open-items file into issues on the board, and mark the file as frozen. Run `bootstrap --apply` first so the labels, milestones and board exist.

1. `roadmap.sh adopt extract <doc>...` asks a model to read each document and writes one row per entry to `<data_dir>/import.json`, with the plan in `<data_dir>/adopt-plan.md`. Standard output holds counts and paths only. Rows you already have, edited or not, are kept as they are; running it again adds only new entries (a row you delete from `import.json` is added again by the next extract: set `skip: true` on it instead), and a chunk of the document that has not changed is not sent again (its answer is cached in `<data_dir>/extract/`). A row whose `source_prefix` is not verbatim in the document is rejected and listed in the plan.
2. Review `adopt-plan.md` and edit `import.json`. Then `roadmap.sh adopt import` is a dry run that checks every row against GitHub (labels, milestones, board options, parents) and updates the plan; `adopt import --apply` creates one issue per row, adds it to the board, sets Status, Priority, Effort and Workstream, and links the parent as a sub-issue. Progress is saved after every step in `<data_dir>/import.state.json`, so a rerun resumes and creates nothing twice; an issue whose creation was lost in a failed call is found again by a hidden marker at the end of its body. The marker carries a random part kept only in `import.state.json`, and only an issue created after the run started whose body is exactly the one sent counts (the oldest, if several), so an issue someone else opens or edits with a copied marker is never taken for yours.
3. `roadmap.sh adopt freeze <doc> --apply` puts one banner under the document's title saying the live backlog is the board, adds a link to its issue in front of each entry, and tags each other top-level list item "not yet an issue". Without `--apply` it writes only `<data_dir>/freeze-plan.md`. A second `--apply` changes nothing.

An issue title or body is data: it is passed to GitHub as a JSON value and never through a shell.

### Egress: `adopt extract` sends the document to a model

`adopt extract` runs the `claude` CLI in print mode with the model in `adopt.extract_model` (default `haiku`), no tools, no MCP servers, in an empty temporary directory outside the repo. The document text is sent to the model vendor in chunks of about 12,000 characters, as data between marker lines. Do not run it on a document that holds secrets. `import` and `freeze` never contact a model.

The call is `claude -p --model haiku --tools "" --strict-mcp-config --output-format json --json-schema <schema>`. The shape of its answer was checked against the real CLI in December 2026: the rows come back under `structured_output` in the JSON. The module reads `structured_output`, and also a JSON `result` string if a CLI version returns the rows that way. Your own user-level hooks and settings still apply to that call, because it does not run in bare mode; a hook that prints to the terminal can slow it down or add noise. If the CLI rejects a flag after an update, write `import.json` by hand: everything after extract works from that file alone.

### import.json

`{"version": 1, "rows": [...]}`. Every row is an object; only `key` and `title` are required, and an unknown key is an error.

| Key | Meaning |
|---|---|
| `key` | Unique id of the row, 1 to 64 letters, digits and `. _ : -`. Extract derives it from the document and the entry; the import marks each issue with it. |
| `title` | The issue title, one line, at most 256 characters. |
| `body` | The issue body (default empty). The import adds `Adopted from <source>` and the hidden marker. |
| `labels` | Labels as the document names them. Each must be a key of `adopt.label_map` in `project.config.yml` (its value is the GitHub label; `""` drops it) or a label the kit creates (P0 to P3, `triage`, `needs-owner`, `blocked`, `discovered`, `parked`, `tech-debt`, `lesson`, `area:<name>`). An unmapped label stops the import with exit 2 before any call to GitHub; a mapped label that does not exist in the repo stops it with exit 1. |
| `milestone` | A milestone title that exists in the repo. |
| `priority`, `effort` | `P0` to `P3`; `S`, `M` or `L`. Set on the board field of the same name. |
| `status` | A Status option on the board (case-insensitive). Leave it out and the board's own workflow sets it. |
| `workstream` | Text for the board's Workstream field. |
| `parent` | The number of an existing issue, or the `key` of another row (which is imported first). The row becomes its sub-issue. |
| `source`, `source_prefix` | The document and the first 120 characters of the entry, copied exactly; freeze finds the entry with them. Rows without them import fine and freeze skips them. |
| `skip` | `true` leaves the row out of the import and marks its entry "not migrated" on freeze. |

### Many rows

GitHub limits how fast a token may create content, and a long run can reach the hourly cap (roughly 400 new issues in an hour). The module waits and retries; if it gives up, the state file holds what is done, so run `adopt import --apply` again later and it resumes without a duplicate.

## Merge when green

`scripts/roadmap/merge-when-green.sh <pr> <sha-prefix> [--method merge|squash|rebase] [--timeout-min N] [--apply]` merges one pull request in the repo named by `project.config.yml`.

- `<sha-prefix>` is the head commit you reviewed: the full SHA, or at least its first 12 hex digits (a shorter prefix is a usage error, because a 7-digit one can be matched by a pushed commit). If the pull request's head is anything else, it stops with exit 1.
- Without `--apply` it reads the checks once and prints what it would do. It never merges.
- With `--apply` it polls once a minute, up to `--timeout-min` (default 120). It never reads green from one poll: the same set of checks, all passing, and GitHub's overall state SUCCESS when GitHub gives one, must be seen on two polls in a row (a poll that confirms a green one may come after the timeout). The merge names the head it polled, so GitHub refuses it if the branch moved since.
- A check that is registered later than one poll interval can still be missed. The real gate is branch protection with the checks that matter set as required: use it, and treat this script as a convenience on top.
- A check run passes on SUCCESS, NEUTRAL or SKIPPED and a commit status on SUCCESS. Anything else fails. A pull request with no checks is never green.
- A pull request that is no longer open, or that was closed without merging after a merge reply was lost, is not an error: it exits 0 and says which.

Exit codes: 0 merged, or no longer open (dry run: it would merge after one more green poll, or would wait); 1 a check failed, the head moved, it timed out, or GitHub failed; 2 usage, an invalid config, or run from the dormant `.claude/optional/roadmap/` (run `scripts/extras.sh on roadmap` first).

`settings.json` denies an agent running `merge-when-green.sh` (every call, the dry run included) and `cleanup.sh --apply` (the dry run stays allowed), each also with a leading `bash` or `./`, and the merge also as `python3 [-I] scripts/roadmap/roadmap.py merge-when-green`. Deny rules prevent accidents, not attacks: other spellings, such as an absolute path or `env python3 ...`, are not covered.

## Clean up worktrees and branches

`scripts/roadmap/cleanup.sh [--apply]` tidies worktrees and local branches once their work is on the base branch. It is a dry run by default, except that it still runs `git fetch --prune origin` (the base branch is read from `origin`). With `--apply` it:

- removes a worktree under `.claude/worktrees/` whose branch is merged into `origin/<base>`, with no uncommitted or untracked file, not locked, no file touched for two hours, and no ignored file that exists nowhere else (build output and dependency folders do not count; `cleanup.regenerable` adds more);
- deletes a local branch that is an ancestor of `origin/<base>` and that no worktree has checked out (a squash-merged branch is not an ancestor, so it is kept: delete it by hand);
- before that, copies the untracked `docs/reviews/*.md` of every inspected worktree to the main checkout's `docs/reviews/` (`cp -n`: never over an existing file; a dry run prints the copy) and prints `review reports backed up: <n>`; such a worktree is kept, as it holds an untracked file;
- runs `git worktree prune`.

Every other worktree is only reported, and so is one whose `.git` file does not name this repository's own admin directory for it (and that directory the worktree back): no git command is run in it. For the others, git runs through that admin directory (`--git-dir` and `--work-tree`), with `--untracked-files=normal` so `status.showUntrackedFiles=no` cannot hide a file, and a failing `git status` keeps the worktree. The dry run lists every action `--apply` would take, including the deletion of the branch of a worktree it would remove. Nothing remote is changed. With git older than 2.36 worktrees are listed and none is removed. Needs only bash and git (and python3 when `project.config.yml` exists).

A `config.worktree` written into a worktree's admin directory with `git config --worktree` still applies when cleanup reads that worktree, in a dry run as well as with `--apply`, so run cleanup yourself, not an agent (a deny rule covers only the plain `--apply` spelling).

Exit codes: 0 done; 1 a git step failed or the config is invalid; 2 usage, or run from the dormant `.claude/optional/roadmap/` (run `scripts/extras.sh on roadmap` first).

## Exit codes of `roadmap.sh`

| Code | Meaning |
|---|---|
| 0 | Done. |
| 1 | Failed: GitHub returned an error, the work was refused, another run holds the lock, a tool is missing, or the state file does not fit this config. |
| 2 | Usage error, an invalid `project.config.yml`, or invalid rows in `import.json`. |
| 3 | Finished, but manual steps remain (`bootstrap` and `check` only). |

Environment: `ROADMAP_GH_TIMEOUT` is the seconds to wait for one `gh` call (default 60). `ROADMAP_WAIT_SCALE` multiplies every wait, retries and merge polls included (default 1).

A GitHub call that fails with a server error, a timeout or a rate limit is retried up to five times, waiting 5 to 40 seconds, or 60 to 480 seconds for a rate limit. A create that failed with no clear answer is never repeated blind: the module reads GitHub again and creates only what is still missing.

## What stays manual

The module cannot do these, and says so when it ends:

- Rename and add Status options on the board (above).
- Create and set up the board workflows (above).
- Edit `docs/ROADMAP.md`, milestones and priorities: they belong to the owner.
- Merge: run `merge-when-green.sh` yourself, or merge in GitHub.
- Review and edit `import.json` before `adopt import --apply`.
- Run `cleanup.sh --apply` yourself.

## Files

| File | Purpose |
|---|---|
| `roadmap.sh` | The entry point for `init`, `check`, `get`, `bootstrap` and `adopt`. |
| `roadmap.py` | All the logic (python3 standard library only). |
| `merge-when-green.sh`, `cleanup.sh` | The merge and the cleanup, described above. |
| `extract-prompt.md` | The fixed instructions `adopt extract` gives the model. |
| `templates/` | The seeds `init` copies: `project.config.yml`, `ROADMAP.md`, `RULES.md`. |
