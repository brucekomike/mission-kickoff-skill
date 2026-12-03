---
name: mission-kickoff
description: >-
  Kick-start a mission with a six-step bootstrap: check docs, workspace state and goals;
  plan and dispatch supervised workers; integrate their finished branches; then recycle
  worker instances. Use when the user says "kick off a mission", "start a mission",
  "mission kickoff", "bootstrap this work", "what should we work on next", or begins a
  multi-step task and wants the current state and a task plan before doing anything.
compatibility: >-
  Workspace-agnostic and multi-workspace: each workspace declares itself with a
  .config/.mission-kickoff.sh at its root, resolved from the current directory, so
  nothing here is tied to one project (see Step 0). Needs git and bash; step-4 dispatch
  and step-6 cleanup need a worker CLI such as orca-ide, step-5 merging uses git, and
  the optional board lookup in step 3 needs a task-board client such as the deck skill.
  Dispatch and merges are gated by user approval unless MK_MERGE="auto" explicitly
  allows a verified, conflict-free worker branch to be merged.
---

# Mission kickoff

A repeatable bootstrap to run **before most missions**. Gather state, surface the
current priority, then propose a task assignment, run it in this session's task
list, integrate finished branches, and close the workers when the mission lands. Steps
1–3 are read-only; step 4 launches workers **after the user approves the plan**, step 5
merges finished branches according to MK_MERGE, and step 6 only shuts down workers this
mission started.

Resolve `<skill-dir>` from the path this `SKILL.md` was loaded from; do not assume
the current working directory.

## Step 0 — Load the workspace profile

Each workspace declares itself with **`<workspace-root>/.config/.mission-kickoff.sh`**.
One `.config/` directory per workspace holds one dot-file per skill, so nothing is
duplicated across projects. The resolver finds it by walking up from the current
directory, which yields the profile *and* the workspace root in one step — you
select a workspace by **being in it**, not by naming one. Multiple workspaces
coexist with no registry and no selector.

```bash
bash <skill-dir>/scripts/profile.sh --status   # loader, which profile applies, its root
bash <skill-dir>/scripts/profile.sh --list     # every workspace, profiled or not
```

That walk-up lives in the **shared loader** `~/.config/skill-config/loader.sh`
(canonical copy in [bk-skills](https://github.com/brucekomike/bk-skills)), so every
skill answers "which workspace am I in?" identically. If the loader is missing,
`profile.sh` exits `3` and prints how to install a bundle — it does not guess.

Resolution order, first hit wins: `$MISSION_KICKOFF_CONFIG` (explicit file) →
nearest `.config/.mission-kickoff.sh` above `$PWD` → `~/.config/mission-kickoff/config.sh`
(machine fallback, for running outside any workspace) → none.

A profile may define: `MK_PROJECT_NAME`, `MK_DOCS_OF_RECORD` (array),
`MK_REPO_MAP_DOC`, `MK_AGENT_SPACE`, `MK_GOALS_FILE`, `MK_TODOS_DIR`,
`MK_TASK_BOARD_NAME`, `MK_TASK_BOARD_CMD`, `MK_INVENTORY_CMD`, `MK_SWEEP_LOG`,
`MK_SWEEP_TAIL`, `MK_SCAN_DEPTH`, `MK_SCAN_EXCLUDE`, `MK_ORCA` (worker CLI, e.g. `orca-ide`),
`MK_AGENT` (preferred worker agent), `MK_FORGE_PERSONAL_CMD`, `MK_FORGE_PRIVATE_CMD`
(which CLI files a repo, per workspace — see step 4), and `MK_MERGE` (`ask` | `auto`,
whether finished worker branches are merged without asking — see step 5). Never hardcode `MK_WORKSPACE_ROOT` in a
workspace profile — start the file with the one self-locating line from
`config.sh.example`, which derives it from the file's own location. Setting it by
hand is only for the global fallback, where there is no marker to derive from.

`MK_SCAN_DEPTH` must cover the **deepest** repo, not a round number: at `5` a
workspace with `<root>/x/repos/<ns>/<repo>/.git` silently under-counts, and a
survey that misses repos reports "0 unpushed" about work it never looked at.

**If there is no profile, do not invent paths.** Ask the user for the workspace
root and where goals/todos live, or infer them from the repo layout and say what
you assumed. Every unset variable below means "skip that source and say so", never
"guess a plausible path". `$MK_ORCA` is written as `ORCA` in steps 4 and 6; on Linux
that is `orca-ide`, never bare `orca` outside an Orca-managed terminal.

A workspace root is normally **not** a git worktree, so `.config/` sits above every
repo in the tree and is committed nowhere. Profiles are written mode `600` and may
hold credentials — keep them out of any repository, and if a root *is* a repo, add
`.config/` to its `.gitignore` rather than letting a token reach a remote.

## Step 1 — Check the documents

Read the docs of record, in the profile's order (`MK_DOCS_OF_RECORD`) — typically a
roadmap or status page, a workspace overview, and a catalog of pointers
(`MK_REPO_MAP_DOC`) covering repos, remotes and layout.

**Verify, don't trust.** A roadmap can assert progress that never landed. Before
planning around a "done" claim, confirm it against git/disk (e.g. `git -C <repo>
log --oneline -5`, check the file/branch actually exists). Treat any doc status as
a hypothesis until checked — including the paths the profile itself names, which
drift when repos move.

## Step 2 — Check the workspaces

Run the bundled read-only survey (categorized git state + latest stewardship sweep):

```bash
bash <skill-dir>/scripts/scan-workspace.sh            # workspace from cwd's profile
bash <skill-dir>/scripts/scan-workspace.sh <root>     # or name a root explicitly
bash <skill-dir>/scripts/scan-workspace.sh -l         # list profiled / profile-less roots
```

Interpret it: which repos have local changes or unpushed commits, which branch each
is on, and what the last stewardship sweep did (`MK_SWEEP_LOG`, if set). Rows are
grouped by the first path component under the root, so the categories are whatever
the workspace actually uses. `no-upstream` means "no tracking branch", which is not
the same as "in sync" — treat those repos as unbacked-up.

If the profile sets `MK_SCAN_EXCLUDE`, those subtrees are left out of the table but
still **counted and named** on the summary line — a hub workspace skips a nested
tree that owns its own profile, and reporting nothing at all would make "0 unpushed"
read as full coverage. Say which roots were excluded, and survey them from their own
workspace if the mission needs their state.

**Survey caveats — the table is a measurement, not the truth:**

- A directory containing a **`.noscan`** dot-file is excluded subtree-wide, counted and
  named in the summary (`MK_SCAN_NOSCAN=0` lists them again). The same flag is honored by
  workspace-clean and workspace-qa. Use it for trees that are deliberately out of survey
  scope; it is not a way to hide work — the skip is always reported.
- The survey uses plain `find`, which never descends a symlinked directory, so a repo
  reached through a symlink is invisible to it. The `vendor/` exclusion
  (`MK_SCAN_VENDOR`) is deliberate — vendored clones and symlink-consolidated
  checkouts are out of scope by design. Elsewhere, a falling repo count after a
  symlink consolidation is silent loss: re-measure with `find -L` and reconcile
  against the totals line before trusting coverage.
- Repo paths may contain spaces, and the table is whitespace-separated — a
  field-based post-filter (`awk` on columns) garbles or silently drops those rows.
  Reconcile any filtered view against the script's own summary line, or skip the
  table and measure directly with a `git -C` loop.
- `unpushed` counts against the **local** remote-tracking ref. A stale ref hides a
  remote that moved since the last fetch, so push state cannot be answered from
  `git status` alone — fetch before quoting it. The survey count is an inventory, not a
  push decision: when proposing any push, get the verdict from the push skill's
  `push.sh decide` in that repo.
- Another session may commit to the same checkout while you inspect it: re-measure
  git state immediately before quoting it. And when inventorying a worktree you
  have yourself edited, account for your own changes instead of reporting them as
  pre-existing findings.

Only if the mission needs **live fleet state**, run the inventory tool
(`MK_INVENTORY_CMD`). Such a tool usually SSHes to hosts — keep concurrency low
(≤8) and never let it write.

## Step 3 — Find current goals

Cross-reference these sources, in order, to establish the current priority:

1. `MK_GOALS_FILE` — agreed long-term outcomes. May be uninitialized or empty; if
   so, say that and fall through rather than treating silence as "no goals".
2. `MK_TODOS_DIR` — shared list, per-agent lists, and any named plans. Collect open
   `[ ]` items with their owner/status/date.
3. The task board (`MK_TASK_BOARD_NAME` via `MK_TASK_BOARD_CMD`) — milestones and
   product cards across their columns. Read the board tool's own docs for its
   argument shape; do not assume flag names. A forge such as GitLab may have no
   milestones at all — do not go looking there if the board is the tracker.
4. The roadmap's top-priority items from Step 1.

Synthesize: what is the **single most important outcome** right now, what blocks it,
and which open tasks advance it. Respect todo ownership — only plan to edit items
you own; preserve other agents' in-progress work.

## Step 4 — Assign tasks

Decompose the mission into **independent** tasks. Present a short plan to the user
(task → target repo/worktree → agent → expected outcome) and **get approval before
launching anything**. Dispatch is a shared-state action.

Below, `ORCA` means the worker CLI from the profile (`$MK_ORCA`, e.g. `orca-ide`);
steps 4–6 are the only places this skill touches shared state.

### 4a — Create the task list in this (master) session first

Write the approved plan down as orchestration tasks **before** starting any worker,
so the list is the mission's durable record instead of something held only in your
own prose. `run-create` binds a Run to the calling session, and every later
`task-create` / `task-list` is scoped to it automatically (output reports
`"scope":{"run":…,"source":"bound"}`):

```bash
ORCA orchestration run-create --objective "<the outcome this mission reaches>"
ORCA orchestration task-create --task-title "<short title>" --spec-file <absolute/brief.md>
ORCA orchestration task-create --task-title "<dependent title>" --spec "<brief>" \
  --deps '["<task_id>"]'
ORCA orchestration task-list --brief          # id, status, title, deps
ORCA orchestration task-list --ready --brief   # only what may be dispatched now
```

A task's `--spec` **is** the brief the worker receives, so write it as one: the
guardrail block below, plus the completion command. `--parent` groups tasks into a
graph and `--deps` gates them — a dependent stays `pending` until every dependency
is `completed`, then flips to `ready` by itself, so `--ready` is the only scheduler a
DAG needs. Statuses are `pending · ready · dispatched · completed · failed · blocked`.

If this session already has a Run (`run-current` names one), reuse it. Passing
`--spec` to `worker-start` with no bound Run silently creates a new one, which is how
a mission ends up scattered across namespaces nobody can list.

### 4b — Start workers bound to those tasks

```bash
ORCA orchestration worker-start --task <task_id> --worktree current --agent "$MK_AGENT"
```

Prefer `--task` to `--spec`: binding a pre-created task hands the spec over as a
worker preamble and the task moves to `status=dispatched` with an `assignee`
terminal, whereas `--spec` can start a terminal that never received its brief (see
the first gotcha below). Keep `--spec` for the case where you deliberately have no
task list.

- Prefer the owner's chosen agent (`MK_AGENT`). Add `--model` only if the user named
  one.
- `--worktree current` shares your workspace; use `--worktree new-child --name <n>`
  to isolate, or `--worktree new-top-level --repo id:<repoId> --name <n>` for a
  standalone checkout (`ORCA repo list --json` gives ids — they are under
  `.result.repos`, not the top level). Let `worker-start` make the checkout; never
  create it yourself.
- For a hand-off with **nothing expected back**, use the plain worktree route
  instead: `ORCA worktree create --name <n> --no-parent --agent <a> --prompt "<brief>" --json`.
- Start every independent worker, then **end your turn** — the supervisor wakes you
  when they report. Do not poll or run watch scripts. Answer worker questions with
  `ORCA orchestration reply --id <message_id> --body "<answer>"`; steer with
  `ORCA orchestration send --to dispatch:<id> --subject ... --body ...`.
- Track milestone-level items on the task board as they progress.

### Worker-dispatch gotchas

**A successful launch does not prove the task was delivered.** `worker-start` can
create the worktree and start the CLI but never hand over the prompt — reproduced
with both `--spec` and `--spec-file`. The agent then sits at a fresh idle prompt and
the worktree is `dirty=0` at the base commit. `ok:true` plus a dispatch id is **not**
evidence the work began, and the receipt will not tell you either way: its keys are
`dispatchId`, `taskId`, `runId`, `runCreated`, `state`, `agent`, `mode`, `terminal`,
`workspace`, `keptOpen`, `next` — there is **no** delivery-outcome field. (`agent
launch`, a different command, does report `result.launch.prompt.outcome`; do not go
looking for that here.) `state: ready` is the *suspicious* signature, not a success.

Verify delivery out of band, then confirm the agent actually started:

```bash
ORCA terminal read --terminal <handle> --screen     # idle "Type your message" banner = NOT delivered
ORCA orchestration worker-list --json               # want outcome=in_progress AND liveness=live
```

Rising `Context …% used`, thinking/tool output on screen, or new commits all confirm
it began. If it is idle, deliver the brief with `send` (do not edit the worktree
yourself or type into its terminal):

```bash
ORCA orchestration send --to dispatch:<id> --type dispatch \
  --subject "<title>" --body "<full task brief>"
```

Flags are `--subject` + `--body` + `--type`; there is no `--text`. Diagnose with
`ORCA orchestration worker-list --json` (dispatchId / state / liveness / workspace)
and `ORCA terminal read --terminal <handle> --screen`.

**Completion must be a typed event, not prose.** A worker that merely writes
"worker_done: ..." into a `--type status` message has *not* reported: the dispatch
stays open and the supervisor later escalates "worker stopped without reporting".
Only the typed event closes it. So when you deliver a brief by `send` — which
carries no task/dispatch preamble — **paste the exact completion command into the
brief**, with both ids resolved:

```bash
ORCA orchestration send --to coordinator --type worker_done \
  --outcome succeeded --task-id <task_id> --dispatch-id <dispatch_id>
```

**Check dispatch state before re-emitting a completion.** The worker list's `state`
(`succeeded` vs `in_progress`) is authoritative; an inbox can hold both a rejected
first attempt and the corrected event that later landed. A coordinator's claim that
"the dispatch is still open" may rest on the stale rejection, and re-sending over a
settled task creates a duplicate report and misattributes the outcome. Look up
`state` first; only re-emit while it is genuinely `in_progress`.

**Reporting route:** only `worker-start` workers report back and appear in the
worker list. `worktree create --prompt` is fire-and-forget — tracked nowhere,
reports nothing — so use it only for true hand-offs where the user works in that
chat.

**Which forge and CLI.** When a task creates or files a repo, follow the profile's
`MK_FORGE_PERSONAL_CMD` / `MK_FORGE_PRIVATE_CMD` rather than defaulting to whatever CLI
is on `PATH` — typically personal projects go to one forge and testing or private
repos to another. Per-host CLI shortcuts are often **shell functions** defined in
`~/.bashrc`, which every agent tool shell cannot see; `type <fn>` returning nothing
proves only it is not in the non-interactive environment, not that the alias is
missing. Run the expansion the profile records (for example
`GITLAB_HOST=<host> glab …`) instead of reporting the command unknown, and confirm the
host with the tool's own status call rather than assuming.

**Guardrails to embed in every worker brief:** no force-push; no secrets in output
or commits; push only to the repo's configured real origin — verify
`git remote get-url origin` immediately before pushing, never a proxy-substituted
remote; unsigned Conventional Commits with no co-author trailer; no commits to the
protected branch, no worker-side merges (the coordinator integrates finished branches at
step 5 according to `MK_MERGE`), no merge request unless asked; no production writes or
live-system logins without explicit owner approval in the brief; work only in the
assigned worktree; capture real exit codes (`cmd >log 2>&1; echo EXIT=$?`) and verify
against git/disk before claiming done — a piped log is not proof.

## Step 5 — Integrate finished branches

When a worker has reported done (typed `worker_done`, outcome `succeeded`) and its branch is
verified against git, integrate it. **Workers never merge; you do**, from the checkout that
holds the base branch, through the **`git-policy`** skill's `merge.sh` helper — never a hand-typed `git merge`:

```bash
bash ~/.agents/skills/git-policy/scripts/merge.sh policy --repo <repo>                     # ask | auto, and its source
bash ~/.agents/skills/git-policy/scripts/merge.sh branch <feature> --repo <repo>             # auto: merges
bash ~/.agents/skills/git-policy/scripts/merge.sh branch <feature> --repo <repo> --approved  # ask: after the user's yes
```

| `MERGE_MODE` (or legacy `MK_MERGE`) | what you do |
| --- | --- |
| `ask` (default; also when unset or invalid) | Say what the branch contains (`git log --oneline <base>..<feature>`), **ask whether to merge it**, and do nothing until they answer. Only after a yes, re-run with `--approved`. |
| `auto` | Run `merge.sh branch <feature> --repo <repo>` once the worker is done and verified; report the merge commit. No question. |

In either mode the helper stops instead of merging when the base work tree is dirty, the
worker's worktree still has uncommitted changes, or the merge conflicts (it aborts and leaves
nothing behind; exit 4). **Report those to the user; do not resolve conflicts silently or force
a merge.** It uses `--no-ff`, never pushes, never deletes the branch and never rewrites history.

**Merging and pushing are two separate settings.** `MERGE_MODE` decides only the merge.
**Every push decision in this skill — after a merge or any other push proposed during integration —
is governed by `PUSH_MODE` in `git-policy`** (`<workspace-root>/.config/.git-policy.sh`): run
`policy.sh decide push` from the repo and follow that verdict (ASK → ask the owner; NONE/SKIP/BLOCK →
do not push, report the reason). Never infer a push from `MERGE_MODE="auto"` (`MK_MERGE="auto"`),
and never infer a merge from `PUSH_MODE`. If `git-policy` is not installed, do not push; say the merge is
local only.

## Step 6 — Recycle the dispatched instances when the tasks are done

A finished worker **keeps its terminal open**, and the ledger says so separately
from the plan: `worker-list` reports terminal state apart from task status, because
"a completed Task can still own a live terminal". Close the instances once the
mission's tasks have all settled — otherwise every kickoff leaves live agents plus
their helpers running.

Order matters, since recycling destroys the transcript. Collect, then close:

```bash
# 1. take the results in first
ORCA orchestration worker-read --dispatch <id>          # or the report path the brief named
ORCA orchestration task-update --id <task_id> --status completed --result "<one-line outcome>"

# 2. see what still holds a terminal
ORCA orchestration worker-list --terminal-state reclaimable --json

# 3. settled workers — release just that worker's coordinator-owned terminal
ORCA orchestration worker-release --dispatch <id>

# 4. stragglers you are abandoning — unreported, or no longer wanted
ORCA orchestration worker-stop --dispatch <id>
ORCA orchestration task-update --id <task_id> --status failed --result cancelled
```

The contract between the two commands, measured:

- `worker-release` on a running worker **refuses**:
  `dispatch_inactive: … only a settled worker can release. Use worker-stop to cancel
  an active worker.` So release = finished, stop = fenced.
- `worker-stop` returns `state: stopped` with `processAction: closed_agent_terminal`
  and kills the pty; it also stops every helper that worker started, and never
  deletes the worktree, the setup terminal or configured tabs. Do **not** also run
  `terminal close` on the same handle.
- After a `worker-stop`, a later `worker-release` is a no-op (`processAction: none`)
  and reports `archive: terminal [unavailable]`. Read anything you need **before**
  stopping.
- `worker-release` is idempotent (`already_released`). On a runtime advertising
  `orchestration.worker-auto-release.v1`, an accepted `worker_done` already schedules
  that release roughly two minutes later (`autoReleaseAt` in `worker-show` /
  `worker-list`), so an explicit call is for closing sooner or undoing a
  `--keep-open`; check `worker-list` instead of assuming either way. Leave anything
  the user kept open alone.
- Cancelling a task has a fixed order: stop or abandon its worker **first**, then
  `--status failed --result cancelled`. A later `worker-start --retry-of <id>` reopens it.
- Do **not** tidy a finished mission with `orchestration reset --tasks`: it takes no
  `--run` filter, so it clears every task in scope including other sessions'. Cancel
  tasks individually.

Finish by proving the recycle happened — `worker-list --terminal-state reclaimable`
empty and no row with `liveness: live` — and report how many instances you closed.

## Output

End with a concise **kickoff brief**: docs state (verified), workspace state
(dirty/unpushed highlights), the current goal/priority and its blockers, and the
approved task assignment — the Run id, each task id with its status and expected
outcome, and the worker handles — plus the merge policy, branches merged or awaiting
the user's yes, and the final task/worker cleanup status. If nothing is actionable, say
so and stop rather than inventing work.

When the mission closes, the brief also states the task list's final statuses and
how many worker instances were released or stopped, with `worker-list` as the
evidence rather than the intent.
