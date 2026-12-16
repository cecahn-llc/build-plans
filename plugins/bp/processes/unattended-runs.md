# Unattended Runs

**Autonomy over speed — and the builder drives each sprint from its own thread.** The builder is whoever
runs the plan. A build plan's sprint runs as one named, live Remote Control session — a thread they open
from the Claude app. (With `capabilities.remote_control` off in `cc.config.json`, it's the same tmux
session in plain `claude`, and "its thread" is that session, reached with `tmux attach`; nothing else here
changes.) It **drives itself**: at the end of every turn its Stop hook reads the stage from the
receipts and carries it on, so it stops for the builder only where it must — to approve its plan, to be
tested before the PR, and for a question it can't settle itself — and each stop is **a question in that
thread**, with buttons and its link on the last line. The plan's **main thread**, the session they ran
`/bp:build-plan` from, launches the sprints and **lets go**: nothing comes back to it. Nothing is
posted anywhere else, nothing is typed into a session, and nothing outside Claude Code is needed — no timer, no service,
no watcher. It runs from a source checkout or from the installed plugin alike.

This doc is the contract the runner and every session it starts hold to. Sections:
§1 the main thread — launch, let go, resume, tick ·
§2 the runner — state, launch, the session's signals, stages and the two stops, spend ·
§3 the Stop hook — how a sprint moves itself on ·
§4 the unattended rule — what a command's question does in a runner session ·
§5 the record — what goes where, and what never goes to GitHub ·
§6 lanes — sprints the plan names as parallel, running at once · §6a two plans at once · §6b planning runs ·
§7 checkpoints and the plan's preview — a checkpoint delivered written, at the plan's own URL.

---

## 1. The main thread

**The plan's main thread launches and lets go.** `/bp:build-plan` finds the next sprint (or set),
starts each in its own thread, and stops. It holds no list, sends nothing and hears nothing; a sprint's
state is in its own thread.

- **Named for what it is.** The main thread is `<project> BP<plan> <short desc>`; each sprint and
  checkpoint thread is `<project> S<plan>.<label> <short desc>` — `my-app S3.1 Sprint threads are
  yours`, `my-app S1.3c Does the agenda sell?`. No issue numbers: the app cuts long names off, and what the
  sprint *is* has to survive. The label comes from the plan line (`init --label`), else the sprint issue's
  `Sprint <label>:` title, else — last resort, logged — `#<n>`. A planning run keeps its name when re-keyed.
- **Same permission mode.** Sprints launch in the main thread's mode — `session-self.sh` reads it from the
  session's own process, `/bp:build-plan` confirms any mode that didn't come from the launch flag, and
  passes it as `init --mode`. A sprint can't run unattended in `default` (prompts on every tool) or `plan`
  (can't edit), so `init` refuses both.
- **Every stop is in the sprint's thread** (§2, §4). Nothing reaches the main thread — no reports, items,
  alarms or messages.
- **Resume is the builder's.** A session that died stays down until `/bp:build-plan` runs again:
  `plan-execute.sh <project> <id> resume` steps every live run, so a dead session is reopened under its
  recorded session id (same link) and a live one is left alone. One line each:
  `RESUME <n> running|reopened|finished|failed <detail>`. A `done` or `stopped` run is never relaunched. A
  plan branch gone from origin comes back from `main` only when nothing ever merged into it
  (`plan-branch.sh`'s `plan_branch_recreate_check`); otherwise it's refused, naming the commit to recreate
  it from.
- **The tick.** When the builder tells the main thread a sprint is done — and every time
  `/bp:build-plan` runs — it asks `plan-execute.sh <project> <id> merged <n>,…`; only `MERGED` (the
  PR is merged *into the plan branch*) is ticked. The tick is one plan write, without asking: the line
  ticked with what it left for later sprints and its spend (`build-plans.md` §2), new Before-the-next-sprint chores and a Re-plans line (its
  issues were closed on merge, by workflow — the tick names any still open, and closes none); `/bp:build-plan-update` corrects it. Then the next set launches — the
  first unticked sprint and its In parallel partners, a second as a lane, an unfiled one as a planning run
  — unless Before the next sprint has items or a checkpoint is next, when it asks instead. A spike is
  never launched: the main thread shows it and waits for the builder's report-back, which ticks it. A set
  never launches before every step ahead of it is ticked. The last tick says the plan is ready for
  `/bp:build-plan-complete`.
- **The main thread never builds a sprint.** Sprints run only as runner sessions, through `/bp:issue-start`
  → `/bp:review` → `/bp:pr` — never as subagents, never without `/bp:review`. "Keep going" there means ticking,
  launching the next set, or resuming a dead run — never doing a sprint's work.

## 2. The runner

`scripts/plan-execute.sh <project> <plan-id> init <sprint> [--label <l>] [--parallel-with <n,n>] [--mode <m>] | init --checkpoint <label> --title <name> | init --planning <label> --title <name> | rekey | merged | step | stop | status | machine | stage | finish | resume`,
each taking `--sprint <n>` (or `c<label>` for a checkpoint, `p<label>` for a planning run) to address one
run (§6, §7). A script, not a session — no model, no conversation. Callers:

- `/bp:build-plan <project> <id>` — the human start: `init`, then one `step`, which launches the
  session; `resume` when it runs again; `merged` for the tick.
- **The sprint session itself** — its Stop hook calls `stage` (read-only) at every turn's end and
  `finish` at `done` (§3); a planning run calls `rekey` on its approval.
- **the builder** — `stop` to stop supervising (the session stays open).

**Where it runs from.** The scripts find their docs and templates through `scripts/cc-home.sh` —
two levels up in a source checkout, one in the installed plugin (`$CLAUDE_PLUGIN_ROOT`), and
for a session's own copy in `.bin/`, the `.cc_home` breadcrumb the launch wrote. The registry is the
environment's `CC_REGISTRY`, else a `registry.json` at that home, else config `registry`. The plan
branch is looked up in one place, `scripts/plan-branch.sh`.

**Files**, all in `$CC_PLAN_STATE_DIR` (config `plans.state_dir`, default
`${CLAUDE_CONFIG_DIR:-~/.claude}/cc-plans`). A live run records its state dir in its own session
settings, so changing the default never strands a run already going. The plan's current run is `<repo-name>-<plan-id>.json`; each sprint's session has its own
files, `<repo-name>-<plan-id>.s<sprint>.*`, so a finished sprint's still-open session never touches the
next sprint's:

| File | Holds | Written by |
|---|---|---|
| `<plan>.lane.<n>.json` | a lane's run (§6): the same fields, plus `lane`, `worktree`, `port`, `plan_branch` | the runner, under the lane's own lock |
| `<plan>.json` | the sprint (or checkpoint, `kind: checkpoint`, §7; or planning run, `kind: planning`, §6b), its name, stage (what the receipts say now — the stage it was launched at is `last_prompt.stage`), the `permission_mode` it launches in, the plan's `preview_url` when it has one, `status` (`ready · done · stopped`, and `handover`, §6; a `stuck` or `capped` left by the runner before plan 3 counts as live, and its next step makes it `ready`), the session id, tmux name and link, the spend, the counters behind the run numbers | the runner, under the plan's lock |
| `.s<n>.session.json` | what the session is doing — `state` (`working · idle`), when, the builder's last input, the session's running cost, `asks` (questions the builder answered there), the background work it's waiting on (`bg`), and the Stop hook's own memory (who began the turn, the stop it waits at and whether it has asked, the last stage signature) | **the hooks only** |
| `.s<n>.control.json` | what the hooks read — the session's name and link, the spend of its earlier sessions, and where its runner copy and state are | **the runner only** — so neither side can overwrite the other's values |
| `<plan>.log` · `<plan>.lane.<n>.log` | the run's log — every line the runner logged for it; `resume` quotes the last one when a reopen fails | the runner |
| `.s<n>.nudged` | when the runner launched it with a prompt — busy from then, whatever a hook last said | the runner |
| `.s<n>.settings.json` · `.s<n>.system.md` · `.s<n>.bin/` | the session's hooks, status line and `env` (`CC_UNATTENDED=1`); its standing instructions; a copy of the whole `scripts/`, so a long session outlives the runner snapshot it was launched from and its hook can ask `stage` | the runner, at every launch |

A finished run (`done` or `stopped`) is set aside as `<plan>.sprint-<n>.json` when the plan's next sprint
starts; a live one refuses — unless the plan names the new sprint as parallel with it, and then it's a
lane (§6). None of it is a record (§5). Writes are atomic (tmp + `mv`).

**The session's signals** — `scripts/session-hook.sh`, wired by the settings file:

| Hook | Writes |
|---|---|
| `UserPromptSubmit` | `working`, and who began the turn: the runner (its token, `.session.json.runner`), another session (`<cross-session-message`), a background task (`<task-notification` — which also clears its `bg` entry), the builder handing it back (`carry on`, `continue`, `go on`, `keep going`, `resume`, `go ahead` at the start), or the builder (anything else — *the builder typed*) |
| `Stop` | the decision of §3 — carry on with the next stage, ask at a stop, or end the turn (`idle`) |
| `PostToolUse` on AskUserQuestion | `working`, *the builder answered*, and one more `asks` |
| `PostToolUse` on Agent / Task / Skill | an agent launched in the background → an entry in `bg`, keyed by the tool use and any task id its result names; its `<task-notification>` (at `UserPromptSubmit`) clears it |
| the status line | the session's running cost (`cost.total_cost_usd`, which spans reopens), and shows `<name> · $<spent>` |

**Each `step`** (under the plan's lock) logs exactly one line per run — `step <run> #<sprint>
stage=<s> status=<s> exit=<exit> — <why>` — whichever way it ends:

1. **No live session** → start it, or reopen the recorded one by its session id
   (`rc-launch.sh --session-id`), in the run's permission mode, with its name, settings and system
   prompt, and the stage's next step as the opening message — the only thing the runner ever sends a
   session. Reopening keeps the same claude.ai link. A session that's up despite a non-zero rc-launch
   exit is adopted; if its opening message wasn't confirmed, the log says so (one "carry on" in its
   thread starts it). First the plan **claims the checkout** — held by the plan for as long as its session
   is open; when another plan's session is in the checkout, this plan takes a worktree of its own (§6a).
   Unreadable receipts → no launch, next step.
2. **Spend** — recorded (below).
3. **Otherwise nothing is sent.** The step records the stage, finishes a sprint whose PR is open or
   merged (below), and logs whether the session is working, idle, or waiting at a stop.

**The stage** is re-derived from the receipts — never trusted from the session — by `stage.sh` plus the
runner's two holds, which only unattended runs have:

| Receipts | Stage | The next step (the Stop hook's instruction) |
|---|---|---|
| no sprint branch, or no plan doc | `start` | run `/bp:issue-start` — post the plan, then end the turn |
| plan posted, no `tmp/runs/<n>.approved` | `approve` | **Stop A** — ask for the approval in the thread |
| branch and plan approved, no review | `build` | build from the plan, `/bp:commit` as you go, then `/bp:review` |
| review stale | `review` | `/bp:review` on HEAD — it asks the builder to test as its browser pass starts |
| review fresh and **clean**, no PR, no `tmp/runs/<n>.tested` holding HEAD | `test` | **Stop B** — ask the builder to test HEAD (or confirm what changed since they did) |
| review fresh (clean and tested, or not clean) | `pr` | `/bp:pr` — which merges into the plan branch itself when the review is clean (`pr.md` Step 7.6) |
| a PR open, but the plan branch moved since its review (`STAGE_BASE_MOVED`) | `sync` | merge the plan branch in, `/bp:review`, `/bp:pr` again — the merge race (§6) |
| a plan-route PR open, its review stale | `review` | `/bp:review`, then `/bp:pr` |
| a plan-route PR open, fresh and clean, not merged (held for a passing reason) | `pr` | `/bp:pr` again |
| a PR open or merged | `done` | none — the end, below |

**The two stops are asks in the sprint's thread** — AskUserQuestion, with the link to what the builder is
deciding on its own line at the bottom.

- **Stop A, the plan.** `/bp:issue-start` under the runner posts the plan, writes `tmp/runs/<n>.plan-note`
  (the plan's URL — for a sprint issue, the issue itself — and its *In plain terms*; a planning run writes
  `tmp/runs/p<label>.plan-note` instead, after `/bp:issue-start`) and ends its turn — never plan mode. The Stop
  hook then has the session ask: the In plain terms, **Approve it** / **Change something** / **Not yet**,
  the sprint issue's URL last. Approved → `date -u > tmp/runs/<n>.approved` and the build starts in the
  same turn.
- **Stop B, testing.** `/bp:review` under the runner, before a PR is open, asks **as its browser pass starts**, while the review
  runs — the dev URL (or the plan's preview), any test login and the sprint issue last — so the builder's
  findings and the review's are fixed in one round. The answer is kept in `tmp/runs/<n>.builder-test` with
  the SHA they tested. A clean review whose HEAD is the one they tested writes
  `git rev-parse HEAD > tmp/runs/<n>.tested`; commits since (the fixes) get one short "still good?" ask
  first. A `test` stage at a turn's end means that hasn't happened: the hook has the session ask again.
- The builder may type the answer in the thread instead of clicking; the session acts on it the same way.
  A re-plan or a new commit changes the stage's signature, so the stop is asked again.

**Spend is recorded, never capped.** The status line writes the session's running cost; the runner
reads it into the run — at every `step` **and at the finish**, so a sprint the hook drives to its PR, and
a planning run re-keyed to its number, report what they really spent. A brand-new session of the
same sprint starts its cost from zero, so a change of session banks what the last one spent. Nothing
refuses a tool call on spend.

**The end.** At `done`: the spend read, the run numbers appended to the **PR body**, the run marked done,
and the runner stops supervising — from the Stop hook's `finish`, or a `step`, whichever sees it first.
The hook says in the thread where it ended (the PR, merged or open, and the spend). The session stays
open for the builder.

**Never**: types into a session, merges into `main`, opens the plan's PR, ticks the plan, advances to
the next sprint, or sends anything to the plan's main thread.

**Every session's browser is its own.** The settings `env` carries `PLAYWRIGHT_MCP_ISOLATED=true`, so
the session's Playwright MCP starts an in-memory profile rather than the shared persistent one — two
browser legs at once never drive each other's pages (`browser-test.md`).

## 3. The Stop hook

**The sprint moves itself on.** When a turn ends, the `Stop` hook asks the runner copy in the session's
`.bin/` for `stage --cache` — the receipts as `stage.sh` last cached them, so no GitHub call per turn —
and decides, in order:

1. **Not supervised** — `stop`ped, or a finished sprint's run set aside by the next one's `init`
   (`stage` says `unsupervised`) → end the turn quietly.
2. **At `done`** → `finish` (§2), and its line in the thread — whoever began the turn, so a PR opened
   in a turn the builder started still ends the run. A `finish` that fails says so (a "carry on" retries it).
3. **The builder began the turn** → end it; they're driving. **Unless it lifted the stop the sprint was
   waiting at** — they typed "approved" and the receipt is written, so the stage moved on — then the hook
   drives again from there. A turn they began with **"carry on"** (or continue, go on, keep going, resume,
   go ahead) is a hand-back, never theirs: the hook drives it, after a halt or any turn of their own. Only the bare phrase counts: "go ahead and fix X,
   then stop" is an instruction, and their turn.
4. **The stage can't be read**, or **60 stages chained** with no prompt between them (the last guard) →
   one line in the thread saying why (once per cause), then the turn ends.
5. **At a stop** (`approve`, `test`) → the first time at this stage and signature, carry on with the
   stage's instruction — *ask the builder*; after that, end the turn and wait. A builder who said "not
   yet", or a turn that ended without an answer, leaves the sprint waiting until they answer or type. A
   builder's turn that changed what they were asked about (typed changes, the plan rewritten — a new
   signature) is asked again.
6. **A background agent still running** — one the session launched async, with no completion notice yet
   (`bg`) → end the turn quietly: no stuck count, no chain, no next-stage prompt. Its
   `<task-notification>` wakes the session. A background Bash (a dev server) never counts — it may never
   finish. An entry older than two hours stops counting, so a lost notice can't mute the stuck rule for good.
7. **No progress** — the turn ended with the same *signature* as the last two since the last prompt
   (the stage, HEAD, the work tree's changes, the plan branch's tip, the plan doc and the run's receipts)
   → end the turn, with one line in the thread: *no progress at <stage> in three turns — over to you*.
   Nothing else is raised. A plan branch that moved is progress, so the merge race (§6) never counts.
8. **Otherwise** → carry on: the hook blocks the stop with the stage's next step as its reason.

**"One line in the thread" is said by the session**: the hook blocks once with the line and an instruction
to say it and end the turn, and the turn end after it (same cause) is the stop. A hook's own message may not
reach the Claude app; the conversation does.

The hook releases the status file while the runner works, so the status line never freezes, and its
settings give it four minutes. It never fails the session: a runner it can't ask is "can't read", and
its errors go to `.s<n>.session.json.hook.err`.

## 4. The unattended rule

Under `CC_UNATTENDED=1`, every command's question resolves this way:

- **It has a *(Recommended)* option** → take it, and mention the choice at the next stop.
- **It has none**, or it's a **one-way door** — a deploy, a migration on real data, an external send, a
  deletion, anything the quality policy calls catastrophic — or a gap in the quality policy → **ask the
  builder in the sprint's own thread**, with AskUserQuestion: the options, the recommended one marked, and
  the link to what they're deciding on its own line at the bottom. `/bp:review`'s new policy classes are asked
  the same way, and the answer is written as the row (`review-by-policy.md` §5).

Gates that are human by design — the plan's PR into `main`, archiving a plan, `/bp:build-plan`
itself — the runner never reaches. The rule changes nothing when a person runs a command.

## 5. The record

**A session's questions, answers and progress are not written to GitHub.** No question, answer or
per-step comments on the sprint issue — more than anyone could sift through.

- **Questions and answers** live in the session; its conversation is their record.
- **Decisions worth keeping** go through the existing docs process: one that clears the ADR threshold
  is a proposed ADR in the plan folder's `decisions/`.
- **GitHub keeps what the pipeline already writes:** the sprint issue — its body carries the implementation plan, written by `/bp:issue-start` (no plan comment) — and the PR, with its review receipt.
- **The run numbers** — wall-clock, dollars, interruptions (questions answered in the thread), idle cost, reopenings — go in the PR body.

## 6. Lanes

**A plan's sprints that its Shape names as parallel run at once, each as a lane.** A plan running one
sprint behaves exactly as before.

- **The main run** is the plan's first: `<repo>-<plan>.json`, the main checkout and its claim (or its own worktree when another plan holds the checkout, §6a), today's
  name. **A lane** is any sprint started while the main run is live: `init <n> --parallel-with
  <sprints>` — refused unless every running sprint is in that list (`/bp:build-plan` builds it from
  the In parallel line) and the plan runs fewer than `CC_PLAN_LANES` sprints (default **2**, the main
  run included).
- **The fork, at `init`:** the plan branch is refreshed once — `origin/main` merged in on a detached
  worktree and pushed (a conflict starts nothing) — then the lane's worktree is cut from it
  (`worktree-create.sh --issue`, which branches a labelled issue off the plan branch). Lanes never push
  the plan branch themselves; `/bp:issue-start` skips its refresh under `CC_LANE=1`.
- **Its own everything:** state file `<repo>-<plan>.lane.<n>.json` and lock, session files
  `.s<n>.*`, tmux name and session name, worktree (recorded; recreated if it's removed while the lane
  runs), and **dev-server port** — the first free from 5200, recorded, handed to the session as
  `CC_DEV_PORT` and named in its system prompt. The main run keeps the app's own port. Receipts are
  read by running `stage.sh` from the lane's worktree, so its plan, review and PR are its own.
- **Never the main checkout.** A lane takes no checkout claim, so the main run and a person can both
  keep working there.
- **Stepping.** `step` with no `--sprint` steps each live lane (its own process, its own lock), then the
  main run — so one `step` per plan (resume) keeps every lane moving. `--sprint <n>` steps only that
  run; `stop` and `status` take it too, and the main run's `status` lists its lanes.
- **Merging, one at a time.** `/bp:pr` Step 7.6 merges through `scripts/plan-merge.sh`: a per-plan lock
  in the repo's git common dir (shared by its worktrees; a holder whose pid is gone is reclaimed), then
  the PR's **real** base must be the plan branch (never trusting the label alone), the plan branch's tip on
  origin must equal the review's recorded `base_sha:` **and** be contained in the reviewed commit, and the
  merge itself is pinned to that commit (`gh pr merge --match-head-commit`). The fork's plan-branch
  refresh takes the same lock, so no push lands between a merge's check and its merge. Moved → no merge: the PR stays open and the
  runner's stage is `sync` — merge the plan branch in, re-review, `/bp:pr` again; a plan branch that
  moved is progress, never stuck (§3).
  Nothing self-merges code reviewed against a plan branch that has since moved.
- **When the main run ends first** (done or stopped) with a lane still running, the lane **takes over
  the plan's file** — the finished run is set aside as `.sprint-<n>.json`, the lane's file moves to
  `<repo>-<plan>.json`, and it keeps its worktree, port and session. A step skips a done plan
  file, so without this the lane would lose its supervisor; a takeover that finds the lane's lock busy
  waits in status `handover` (which a step still steps) and retries on the next `step`. Everything
  that moves a plan branch — a self-merge, a lane's fork, `/bp:issue-start`'s refresh push — holds the
  same per-plan lock, `scripts/plan-lock.sh`. The checkout claim keeps watching the finished main run's session
  (`checkout_tmux`), which may still be open in the checkout — not the lane's. Ports are reserved across
  every live run's file, so a lane that took over keeps its port. `init` checks a new sprint against
  every live run, the main one or not.
- **A lane's dev database** is probed when its worktree is cut (`worktree-create.sh`'s `WT_MIG`):
  pending or unreadable → a warning at `init`, and the session is told to `migrations.sh check` and ask
  before applying (`db-sync.md`). Never applied by the runner.
- **Shared dev databases.** A repo whose dev database is shared across worktrees (registry
  `migrations.scope: repo`) gives lanes no isolation: `init` warns and `/bp:build-plan` says so
  before the yes — a migration in one lane reaches the other. A plan's **preview** (§7) is per plan,
  not per lane, so it isn't the fix for this: two lanes of one plan share it, as they share the plan
  branch it deploys.
- **The end.** Each lane finishes like any run (§2): run numbers in its PR, its session left open. Its
  worktree is a merged branch's, so it can be removed once the run is no longer live. `/bp:build-plan` ticks each merged sprint (§1)
  — two lanes merging close together are ticked both, then launched once.

## 6a. Two plans at once

**A plan whose project checkout is held by another plan's open session runs in its own worktree**
instead of waiting. A plan that starts alone keeps the checkout — the single-plan path is unchanged.

- **Decided at launch, by `step`:** `claim_checkout` answers *held by another plan's live session*, and
  the run takes a worktree — a sprint's cut by `worktree-create.sh --issue` from its plan branch (as a
  lane's is), a checkpoint's a detached checkout of the plan branch under the project's
  `worktree_parent` — plus a port from the lane range (none for a checkpoint: no dev server). Recorded as
  `.worktree` / `.port` / `.migrations` in the plan's own file.
- **It stays there for the whole run**, even once the other plan's session closes — it never claims
  the checkout partway through. A worktree removed under it is cut again, never swapped for the checkout.
- **Only a run that has never launched relocates.** One that started in the checkout (its branch,
  receipts and transcript are there) and finds it taken after a restart waits for it, as before. A
  sprint's first cut refreshes the plan branch first, as a lane's fork does; a checkpoint's worktree is
  re-pointed at the plan branch's tip each time it's used (cut again if it won't move). The checkout's
  owner keeps it while its run is live and has launched there, even with its session down (a restart);
  an owner mid-launch (its step's lock held, no session recorded yet) is not taken over either. Ports
  are picked under a machine-wide lock (`.port.lock` in the state dir), since two plans' steps can run at once.
- **It is its plan's main run, not a lane:** no `CC_LANE`, so its `/bp:issue-start` refreshes the plan
  branch (main merged in, pushed), and it can have lanes of its own (§6). Its system prompt names the
  worktree and port and says it isn't a lane; its migrations are surfaced as a lane's are.
- **"In the checkout"** means neither a lane nor a worktree run: the checkout claim never waits on a
  worktree run's session, and a hand-over from one (§6) carries no `checkout_tmux`.
- **No cap across plans** — a person starts every run, so the count can't grow unattended. `init` logs
  `warning: N live runs — <project> plan <id> #<n>, … already on this machine` and starts anyway;
  `plan-execute.sh <project> <id> machine` prints `CHECKOUT_HELD_BY`, `LIVE_RUNS` and `LIVE_SUMMARY` for
  `/bp:build-plan`.

## 6b. Planning runs

**An unfiled sprint runs as a planning run** — `/bp:build-plan` offers it like any sprint, and
`init --planning <label> --title <name>` starts it, keyed `p<label>` (state `kind: planning`, session files
`.sp<label>.*`). It can be a lane: then its worktree is a detached checkout of the refreshed plan branch,
since there's no issue to cut a branch for yet.

- **Its job:** `/bp:sprint-plan` in planning mode on the plan line's brief (every gate's Recommended answer
  taken and written into the sprint issue; a question with none, asked in its thread), the sprint recorded
  on the plan and labelled `plan-<id>`, then `/bp:issue-start`, which writes the implementation plan into the
  sprint issue's body. Its stage is `file` until `tmp/runs/p<label>.plan-note` exists, then `approve`.
- **One ask covers everything it filed** — the sub-issues, the sprint issue and the plan in its body.
  *"Change X"* edits them in place before any code.
- **On approval, `rekey`.** `plan-execute.sh <project> <id> rekey --sprint p<label> --to <n>` makes it
  sprint `#n`'s ordinary run: the same session, link and name. Its session files keep the key they were
  launched under — the live session's hooks hold those paths — while the run, its control file and a
  lane's state file take the number. Its spend is read from those same session files, so it carries over. Refused for an issue not labelled `plan-<id>`. From there it's §2's sprint: build, review, the
  testing ask, the PR.
- **It is a runner session, not the main thread** — "the main thread never builds a sprint" holds: filing
  and planning are the sprint's own work.

## 7. Checkpoints and the plan's preview

**A checkpoint line runs as a live session too** — `/bp:build-plan` offers it like a sprint, and
`init --checkpoint <label> --title <name>` starts it as the plan's main run, keyed `c<label>` (state
`kind: checkpoint`, session files `.sc<label>.*`). Never a lane: nothing runs beside it.

- **Its job is `build-plans.md` §8, a scenario trial in two passes:** the trial designed into the doc and
  the plan's line linked; **one stop**, where the builder approves the design and confirms their homework;
  then every scenario played against the plan's preview and the doc written — numbers, findings traced
  to code, options, reversal costs, a recommended default — and **never the Decision or
  `status: answered`**, which its standing instructions forbid. No branch, no goal, no review, no PR.
- **Its one receipt** is `tmp/checkpoints/plan-<id>-<label>.md` in the run's work tree (the checkout, or its own worktree, §6a): `title:`, `deciding:`,
  `url:`, `status:`, `designed:`, `played:`. Its status is the stage, read by the session's own Stop hook at every
  turn's end (and by any `step`):
  - absent → `start` (the prompt: design the trial, §8 steps 1–2);
  - `designing` → `design`, the stop — the hook has the session ask once per signature, and the
    signature includes the receipt, so a revised design (`designed:` moved) is asked again;
  - `running` → `trial` (play it and write the doc, §8 steps 4–6), no stop — its `played:` line moves
    after each scenario, so a trial that spans turns is progress to the stuck rule, not a stall;
  - `open` → `done`. Anything else (an `answered` the session should never write) is `start`.
- **The end:** the run finished, and one line in the checkpoint's thread carrying the doc's reader URL —
  then nothing more until the builder answers in the doc; `/bp:build-plan` ticks it once the doc says
  `status: answered`.

**The plan's preview** (`build-plans.md` §8). A main run's `init` runs
`plan-env.sh <project> <id> ensure` — a no-op with no registry `environments` block — so a plan that
predates environments gets one on its first run. The URL is recorded as `preview_url`, handed to the
session as `CC_PREVIEW_URL` and named in its system prompt; a lane's `init` only looks the name up. A
failure (no token, a token that sees more than its one account, a failed migration) is a warning in
`init`'s output and the sprint runs without it. The token is the environment's, else the env file's (config
`plans.env_file`; no default — previews are optional, and a machine that uses them names the file).
