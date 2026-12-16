---
description: Read where a build plan is and do the next thing, from this session — its main thread. Ticks what merged (with its spend), then launches the next step by its kind — a sprint, or the set its In parallel line lets run together (each further one a lane), an unfiled sprint as a planning run, a checkpoint delivered written — each as its own named thread that drives itself and asks you there; a spike is shown and waited on until you report back. No id → the project's only active plan (asks when there are several). Run again to resume. Target-aware.
argument-hint: "[project] [id]"
allowed-tools: Bash, Read, AskUserQuestion, mcp__docs__list_tree, mcp__docs__read_doc, mcp__docs__write_doc
---

The human entry to the plan runner (`${CLAUDE_PLUGIN_ROOT}/processes/unattended-runs.md` — read §2 first). Given a plan id, it finds the plan's next sprint, checks it can run, writes the runner's state and starts the sprint's **live session**: a Remote Control thread named `<project> S<id>.<label> <short desc>` — what it is first, never an issue number — that you open from the Claude app. From there **the sprint drives itself** — its Stop hook carries it from stage to stage — through plan, build, review and PR, and **it asks you in its own thread**: to approve its plan, to test it, and any question it can't settle itself, each with buttons and its link on the last line. **Nothing comes back to this thread**: this is the plan's main thread — it launches, then lets go. Nothing is posted anywhere else, nothing is typed into a session, and nothing about a sprint is written to GitHub but the sprint issue (its plan in the body) and the PR. **When you tell this thread a sprint is done** — or whenever it runs — it ticks every sprint whose PR merged into the plan branch and launches what comes next (Step 5); an unfiled sprint runs as a **planning run** that files and plans it, and asks you once to approve everything it filed. It never reshapes the plan (`/bp:build-plan-update`), never builds a sprint itself, never merges into `main`. With no id it runs the project's only active plan, and asks which only when there are several.

**A plan's steps come in three kinds** (`${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` §2 — read the kind from the line's bold lead): a **sprint** runs as above; a **checkpoint** runs as its own thread that delivers its doc written; a **spike** is something you try elsewhere — nothing is launched for it: this thread shows you what to make and what to bring back, and waits until you report (Step 6). Every tick writes the step's spend on its line.

**Run on a plan that's already running, it resumes**: Step 0.75 reopens every sprint whose session died — under its recorded session id, so its link doesn't change — Step 1 ticks anything that merged meanwhile, and nothing new is launched unless a sprint passes Step 1's checks. Nothing outside Claude Code is involved: no timer, no service, no watcher.

## Step 0 — Resolve the target and the id

`${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` §3. `$REST` is empty or a bare-digit id; anything else → print the usage line from the frontmatter and stop. A doc-only target (no repo) → say the runner needs GitHub, and stop.

**No id — the only active plan.** §5 loads the plans; the active ones are those with `status: active`. Read `build-plans/index.md` too: an active plan missing from its `## Active` lines, or an index line whose plan is archived, is drift — name it in one line, don't fix it here.

- **None** → suggest `/bp:build-plan-create $TARGET_NAME "<brief>"` and stop.
- **Exactly one** → that's `$ID`; say which in one line (*plan <id> — <title>*, a reader URL) and carry on without asking.
- **Several** → **one AskUserQuestion** over them — each option *<id> — <title>* (owner in its description) — plus *none of them*: an id → that's `$ID`, carry on; *none* → stop.

## Step 0.5 — This session: its mode and its name

Sprints launch in this session's permission mode — they run unattended between your answers, so a mode that prompts on every tool would stall them:

```bash
eval "$("$SCRIPTS/session-self.sh")"   # SELF_NAME, SELF_MODE, SELF_MODE_SOURCE, SELF_MODE_OK, SELF_MODE_WARN
```

It exits 1 when it can't find this session's process (a wrapper, a renamed binary) — then `SELF_MODE` is empty: ask the mode question below as if the source were a `guess`, and never pass an empty `--mode`.

**The mode is only certain when `SELF_MODE_SOURCE=flag`** (launched with `--permission-mode`); from `settings` or a `guess` it can't see a Shift+Tab, so ask — one AskUserQuestion: *This session's mode, as its footer shows it?* with `auto (Recommended)`, `acceptEdits`, `bypassPermissions`, and `$SELF_MODE` if it's none of those — and take the answer as `$SELF_MODE`. **Then work the verdict out again from that answer** — the one `session-self.sh` printed came from its guess, and a session switched to `auto` with Shift+Tab would otherwise still be told to switch: `default` or `plan` → `SELF_MODE_OK=0`, anything else → `SELF_MODE_OK=1`; `acceptEdits` → `SELF_MODE_WARN=1`, anything else → `SELF_MODE_WARN=0`. `SELF_MODE_OK=0` (`default` prompts on every tool, `plan` can't edit) → the runner refuses to launch sprints in it: say so, and switch this session's mode (Shift+Tab, to `auto`) before going on. `SELF_MODE_WARN=1` (`acceptEdits`) → say in one line that a sprint in it waits on a yes in its thread for every shell command, and that `auto` doesn't; carry on if they keep it. Every `init` below passes `--mode "$SELF_MODE"`.

**The name.** This thread is the plan's main thread, named `<project> BP<id> <short desc>` — e.g. `my-app BP3 Simpler plan runs` (the short desc from the plan's title, a few words). When `$SELF_NAME` doesn't start with `$TARGET_NAME BP$ID `, suggest it in one line: *name this thread `/rename <that name>` so it's findable beside its sprints.* A suggestion, never a stop.

## Step 0.75 — Resume the live runs

Before looking for anything new, bring back what's already running — a reboot, a crash or a closed pane leaves a sprint's session dead, and nothing else reopens it:

```bash
"$SCRIPTS/plan-execute.sh" "$TARGET_NAME" "$ID" resume
```

One line per live run (the main run and each lane): `RESUME <n> running <url>` — alive, left alone · `reopened <url>` — it was dead, and is back under its recorded session id (same link) · `finished <status>` — it had reached its end · `failed <last log line>` — it couldn't be reopened; say so with that line. `RESUME none` → nothing was running; say nothing. A `done` or `stopped` run is never relaunched. Say each in one line, links on their own lines.

## Step 1 — Find the plan and its next sprint

`build-plans.md` §5 and §6: load the plans, find this one by `id`, resolve `PLAN_BRANCH` and `ON_ORIGIN` with §6's guards. `status: archived` → it's complete; stop. No plan branch on origin (and no merged plan PR) → ask whether it can come back from `main`:

```bash
. "$SCRIPTS/plan-branch.sh"; plan_branch_recreate_check "$TARGET_REPO" "$PLAN_BRANCH"
```

`RECREATE_FROM=main` — nothing ever merged into it — → one AskUserQuestion: *Plan <id>'s branch is gone from origin and nothing ever merged into it. Recreate `$PLAN_BRANCH` from `main`?* — **Recreate it (Recommended)** / **Not now**; on a yes, `git -C "$TARGET_PATH" fetch origin main --quiet && git -C "$TARGET_PATH" push origin "origin/main:refs/heads/$PLAN_BRANCH"` and carry on. `REFUSE_PR=<n> REFUSE_AT=<sha>` → **refuse**: sprints merged there (newest #<n>), and `main` doesn't have them; name the commit to recreate it from by hand (`git push origin <sha>:refs/heads/$PLAN_BRANCH`) and stop. Exit 2 → GitHub couldn't be asked; say so and stop — never guess.

**First, catch up the ticks.** Nothing tells this thread when a sprint merges — you do, or it finds out here. Ask about every unticked line that links an issue in one call — `"$SCRIPTS/plan-execute.sh" "$TARGET_NAME" "$ID" merged <n>,<m>,…` (one fetch, one listing; a line each, `<n> MERGED|OPEN <pr>` or `<n> NONE`) — and each `MERGED` is done: tick it now, by Step 5's tick, before choosing anything. A linked checkpoint whose doc says `status: answered` is ticked the same way.

**The next set** is the first unticked line, in plan order, whose issue isn't closed — **plus every other unticked sprint the Shape's `In parallel` line names together with it**, by name or as a group. **A spike is never in a set:** when the first unticked line is a spike, `$NEXT` is that spike alone, nothing is launched for it, and Step 6 shows it — then stop. Everything after an unticked spike waits for its tick, like any step — **an In parallel partner included**: drop from the set any sprint that sits after an unticked spike in plan order, and say so in one line (*Sprint <m> waits for Spike <n>'s report*). Read the line as written; never infer parallelism from the sprints' contents — the plan says it or it isn't so. Call that set `$NEXT` (usually one sprint). A set waits until every sprint before it in plan order has merged (is ticked). A closed but unticked sprint isn't "next": say so, and that `/bp:build-plan-update` drops it if it was abandoned. **Nothing unticked left** → the plan is ready to close; say Step 5's last line and stop. Also read the machine: `eval "$("$SCRIPTS/plan-execute.sh" "$TARGET_NAME" "$ID" machine)"` — `CHECKOUT_HELD_BY` (another plan's run whose session is in the project's checkout, or empty) and `LIVE_SUMMARY` (every live run on the machine, any plan). Also note which sprint is **already running** (`"$SCRIPTS/plan-execute.sh" "$TARGET_NAME" "$ID" status` — a status of `ready`, plus its `lanes`): a sprint the In parallel line pairs with a running one is offered too, as a lane beside it.

Then check each candidate can run — the first check that fails is that sprint's answer, in one line; drop it and carry on with the rest. When none is left, stop:

| Check | Fails when | Say |
|---|---|---|
| Filed — or a planning run | never fails: a sprint line that says `— not filed yet` runs as a **planning run** (below), and skips the Labelled and Unstarted checks, which are about an issue it doesn't have yet | — |
| Checkpoint unwritten | a **checkpoint** line links its doc (`— [<name>](checkpoints/<file>)`) and that doc says `status: open` | it's written and waiting on you — its reader URL; it's ticked once you've answered it (`status: answered`). A checkpoint with no doc yet, or one still at `status: designing` (its run was stopped mid-way — it picks the design up again), passes: it runs as a **checkpoint run** (below), and skips the Labelled and Unstarted checks, which are about issues |
| Labelled | `gh issue view <n> -R "$TARGET_REPO" --json labels` has no `plan-$ID` | it's on the main route; the runner only runs plan sprints |
| Unstarted | `git -C "$TARGET_PATH" ls-remote --heads origin "<n>-*"` finds a branch | it's already started — finish it by hand, or delete the branch |
| No live run — or a parallel one | `status` shows a live run (`ready`) and the In parallel line doesn't name this sprint together with **every** running one — a checkpoint never runs beside anything | the plan's current sprint is still running — its status; one sprint per plan at a time unless the plan names them parallel. A finished run is set aside by `init` |
| Lane cap | the live runs already number `CC_PLAN_LANES` (default **2**, the main run included) | the plan already runs that many sprints at once |
| Before the next sprint | the plan's `## Before the next sprint` isn't `- none` | those come first — the session would only stop and ask you about them |
| Checkout free | **first sprint only** (nothing live in this plan) **and `CHECKOUT_HELD_BY` is empty**: `git -C "$TARGET_PATH" status --porcelain` is non-empty | the main checkout is dirty — the first sprint's session works there; `/bp:commit` or stash. A lane works in its own worktree and doesn't need it, and neither does a plan whose checkout another plan holds — it goes to its own worktree |

**Spikes.** A spike line (`**Spike <n> — <name>**`) is never launched, filed, labelled or branched — you run it however you like, often in another repo — so none of the checks above apply to it. Step 6 shows it and takes your report back.

**Checkpoints.** A checkpoint line runs as the plan's main run, keyed by its label (`4` for `Checkpoint 4`; `3c` for an older plan's `Sprint 3c (checkpoint)`): a live session that runs a **scenario trial** by `${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` §8. It designs the trial in full from the line's **Learn** and **Trial** (an older line's **I'll decide** and **I'll see**) — the scenarios and their scripts, what's counted, your homework — into the checkpoint doc, links the plan's line to it, and **stops once**, in its thread, for you to approve the design and confirm the homework. Approved, it plays every scenario against the plan's preview and writes the rest — numbers per scenario, findings with screenshots and the code that causes them, options with reversal costs and a recommended default — and ends when its receipt says so, with the doc's reader URL in its thread. It never writes the doc's Decision; you answer there, and it's ticked once you have.

**Planning runs.** An unfiled sprint line runs as a **planning run**, keyed `p<label>` (`p5` for `Sprint 5`), and can be a lane like any sprint. Its session — a runner session, never this one — runs `/bp:sprint-plan` in planning mode on the line's brief, records the sprint on the plan (its link, a *Filed* Re-plans line) and labels it `plan-$ID`, then runs `/bp:issue-start`, which writes the implementation plan into the sprint issue's body. It asks **once**, in its thread, for the approval that covers everything it filed — the sub-issues, the sprint issue and the plan in its body; *"change X"* edits them in place before any code. Approved, it runs `rekey` and carries on as that sprint's ordinary run: the same session, the same link, the same name (`${CLAUDE_PLUGIN_ROOT}/processes/unattended-runs.md` §6b).

**The plan's preview.** On a project with a registry `environments` block, the main run's `init` ensures the plan's own preview (§8 of `build-plans.md`) — for a plan that predates them, this is where it's created — and hands its URL to the session. A failure is a warning in `init`'s output, never a refusal.

**Lanes.** The first sprint started on a plan with nothing live is its **main run** — in the main checkout (or its own worktree, when another plan holds it). Every further sprint started while that runs is a **lane**: its own state, its own worktree cut from the plan branch (refreshed once, with main merged in, before it forks), its own named session and dev-server port, and it never takes the main checkout. Lanes merge into the plan branch one at a time, re-reviewing first if the other merged (`pr.md` Step 7.6). **Two plans at once.** When another plan's session holds the project's checkout (`CHECKOUT_HELD_BY`), this plan's run doesn't wait: at its first step it takes a worktree of its own, cut from its plan branch, with a port from the lane range, and stays there for the whole run. It's still its plan's main run — it refreshes its own plan branch and can have lanes. A plan that starts alone keeps the checkout as before (`${CLAUDE_PLUGIN_ROOT}/processes/unattended-runs.md` §6a). There's no cap across plans: you start every run.

## Step 2 — Confirm

One AskUserQuestion **per sprint that passed**, in plan order — each its own yes, so you can run one and hold the other: *Run Sprint <label> — <name> ([#<n>](<url>)) as its own thread?* — for a lane, *… as a lane beside Sprint <m>, in its own worktree?* — for a checkpoint, *Run checkpoint <label> — <name> as its own thread? It designs the trial, asks you once to approve it and confirm your homework, then plays it and delivers the doc written.* — for an unfiled sprint, *Run Sprint <label> — <name> as a planning run? It files and plans the sprint, asks you once to approve all of it, then builds it.* Say what it runs under: that **it asks you in its own thread — plan approval, testing, and any question it can't settle — and nothing comes back here**; that its spend is recorded in its PR, never capped; and for a lane on a repo whose dev database is shared across worktrees (registry `migrations.scope: repo`), that **both lanes share it** — a migration in one reaches the other. When `LIVE_SUMMARY` is non-empty, say it — *already live on this machine: 2 live runs — my-app plan 2 #40, my-app plan 3 #52* — and when `CHECKOUT_HELD_BY` is set, that this run starts in its own worktree if that plan still holds the checkout at its first step — if the holder's session has closed by then, it takes the checkout as it finds it. Neither is a refusal. Options: **Run it (Recommended)** / **Not now**. Under `CC_UNATTENDED=1` this command is never run — it's the human's start.

## Step 3 — Write the state, start the sessions

For each confirmed sprint, in plan order. `--label` is the plan line's sprint label (`1`, `1b`), which names the thread; `--parallel-with` lists the sprints the In parallel line names together with this one (comma-separated issue numbers) — it's what lets `init` start a lane while another sprint runs; leave it off for a sprint nobody runs beside:

```bash
"$SCRIPTS/plan-execute.sh" "$TARGET_NAME" "$ID" init <n> --label <label> --mode "$SELF_MODE" [--parallel-with <m>[,<k>]]
"$SCRIPTS/plan-execute.sh" "$TARGET_NAME" "$ID" step --sprint <n>
"$SCRIPTS/plan-execute.sh" "$TARGET_NAME" "$ID" status --sprint <n>
```

A checkpoint instead: `init --checkpoint <label> --title "<name>" --mode "$SELF_MODE"`, then `step --sprint c<label>` and `status --sprint c<label>`. A planning run: `init --planning <label> --title "<name>" --mode "$SELF_MODE" [--parallel-with …]`, then `step --sprint p<label>` and `status --sprint p<label>`; in another run's `--parallel-with`, an unfiled sprint is named `p<label>`.

A lane's `init` refreshes the plan branch (main merged in, pushed) and cuts the lane's worktree before writing anything — a merge conflict there stops it with nothing started; say so: the conflict wants resolving by hand (`/bp:issue-start`'s refresh) first. `step` launches the session and returns once it's up — the work itself runs in the session. Any other non-zero exit from `init` means a run appeared meanwhile; say so and skip that sprint. If `status` shows no `tmux` (or a `url` is missing while Remote Control is on), the session didn't come up: say so with the runner's last log line (the run's log, `<state dir>/<repo>-<id>.log`), and that running `/bp:build-plan $TARGET_NAME $ID` again retries it. A log line saying *its opening prompt wasn't confirmed* → the session is up but idle: say "carry on" in its thread to start it.

## Step 4 — Hand off, and let go

From each `status`, lead with **each session's link on its own line** — that's where the sprint is; with Remote Control off (`capabilities.remote_control`) there is no link, so lead with `tmux attach -t <its tmux>` instead — then its name, the stage, its `preview_url` when there is one, and for a lane — or a run in its own worktree because another plan holds the checkout — its worktree and dev port, plus any warning its `init` printed (the live runs already on the machine, a shared dev database, unapplied migrations in the new worktree, a preview that couldn't be ensured, a sprint with no label). Then:

- **It drives itself, and asks you there.** Each sprint's Stop hook moves it from stage to stage; nothing needs a timer. Its stops are questions in its own thread, with their links at the bottom — nothing arrives here.
- **Stepping in** — type into a sprint's thread any time. A turn you start there is yours: the sprint stops when it's done. It picks up again when your answer lifts the stop it was waiting at, or when you say **"carry on"** (continue, go on, keep going) — that hands it back to drive itself.
- **The end** is a PR — merged into `$PLAN_BRANCH` on its own when the review is clean and you've tested it (`/bp:pr` Step 7.6), its issues closed by the repo's close-on-merge workflow however it merged, otherwise open for you — with the run numbers and the review receipt in its body. **Tell this thread when it's done**, and it ticks the plan and launches what's next (Step 5). **A checkpoint's end** is its written doc; answer in the doc, then tell this thread.
- **Nothing watches a sprint from here.** A session that dies stays down until you run `/bp:build-plan $TARGET_NAME $ID` again, which reopens it.
- **Homework, one step early.** When the step after the one just launched is a checkpoint whose line carries **Homework:**, say it now, in one line: *the step after this is Checkpoint <n> — <name>; before it runs you owe: <the homework>.* No Homework field, or the next step isn't a checkpoint → say nothing about it.
- **A setup piece you turned down, once a month.** A config written by `/bp:setup` records the optional pieces declined (`setup.declined`); a config without that block never says anything here. Run:
  ```bash
  CFG="${CC_CONFIG:-$HOME/.claude/cc.config.json}"; TODAY="$(date +%F)"
  DUE="$(jq -r --arg t "$TODAY" '(.setup.declined // {}) as $d | (.setup.reminded_at // "") as $r
    | if ($d | length) > 0 and ($r == "" or (($t | strptime("%Y-%m-%d") | mktime) - ($r | strptime("%Y-%m-%d") | mktime)) >= 30*86400)
      then ($d | keys | join(" ")) else "" end' "$CFG" 2>/dev/null)"
  if [ -n "$DUE" ]; then
    echo "remind: $DUE"
    N="$(mktemp)"; jq --arg t "$TODAY" '.setup.reminded_at = $t' "$CFG" > "$N" && mv "$N" "$CFG"
  fi
  ```
  `remind:` names keys → one line, naming each piece in plain words (screenshots → review screenshots, previews → per-plan previews, remote_control → sprint threads in the Claude app): *you turned down <pieces>; set them up any time with `/bp:setup`.* No vendor names. Nothing printed → say nothing.

Then stop. **This thread never builds a sprint.** Sprints run only as runner sessions, through `/bp:issue-start` → `/bp:review` → `/bp:pr` — never as subagents here, never without `/bp:review`. "Keep going" here means one of: tick a sprint that's done, launch (Step 3) the next set that passes Step 1's checks, or resume (Step 0.75) a run whose session died. Never write a sprint's code, plan or review in this session, and never run its commands here — however small it looks.

## Step 5 — A sprint merged: tick it, then launch what's next

When you say a sprint is done — and for each sprint Step 1's catch-up finds merged — **without asking**. A wrong summary is one `/bp:build-plan-update` away, and asking every time would put a stop back between every sprint.

**1. Merged into the plan branch? Only then.**

```bash
"$SCRIPTS/plan-execute.sh" "$TARGET_NAME" "$ID" merged --sprint <n>
```

`OPEN <pr>` → the PR needs you (it was left open — not clean, a draft, or held): say so with the PR link and **tick nothing**. `NONE` → nothing reached the plan branch; say so, tick nothing. `MERGED <pr>` → go on.

**2. Tick it — one `write_doc` on the plan** (`read_doc` first, under §4's contract), from the merged PR's body and the sprint issue (`gh pr view <pr> --json body`, `gh issue view <n> --comments`):

- the line flips `- [ ]` → `- [x]`, its brief replaced by 0–3 **Left for what follows** bullets a later sprint needs — the next migration number, a pattern later work must reuse, a prerequisite it created, something deferred to a named sprint; never a changelog. A checkpoint's: the decision it settled.
- **its PR and spend, after the issue link**, always in that order (`build-plans.md` §2): `— [#<n>](<url>) · [PR #<pr>](<url>) · $<x>` — the PR added if it isn't there already; the dollars from the merged PR's run numbers, the `- **Dollars:** $<x>` line the runner appends to the body when a live run finishes (`plan-execute.sh finish`). A sprint run by hand has none → ` · spend not recorded`. A checkpoint carries none.
- `## Before the next sprint` rewritten: any chore this sprint created (a promote, a seed, a bootstrap, an open review that needs a person), kept alongside the earlier ones not yet done; `- none` when clear.
- `last_reviewed:` → today, and one line under `## Re-plans`: `- YYYY-MM-DD — Ticked <sprint name>.`

The tick closes nothing: the repo's close-on-merge workflow closed the sprint's issues when it merged (`${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` §7). **It checks, though** — a merge the workflow didn't see (a plan branch cut before its repo had it, Actions off, a repo the rollout missed) would otherwise leave them open, unseen until completion:

```bash
FB='([.labels[]?.name] | index("feedback"))'
{ gh issue view <n> -R "$TARGET_REPO" --json number,state --jq 'select(.state == "OPEN") | .number'
  gh api "/repos/$TARGET_REPO/issues/<n>/sub_issues?per_page=100" --jq ".[] | select(.state == \"open\" and ($FB | not)) | .number"; } 2>/dev/null
```

Nothing printed → say nothing. Any number → name them in Step 3's lines: *still open after the merge — the close-on-merge workflow didn't run for this one: #<n>, … (close them on GitHub, and check the repo's Actions tab)*. Never close them from here — one closer. Two sprints merging close together: tick both, in one write or two, then launch once.

**3. Say what was written** — the ticked line's bullets, its spend and the Before-the-next-sprint chores, in a few lines here — plus Step 4's homework line when the tick makes a checkpoint with **Homework** the next step, or the one after it. A brief change it implies for a later sprint (a candidate that moves, a new prerequisite) is a suggestion for `/bp:build-plan-update` — never written here.

**4. Launch what's next — or ask.** Re-read the plan and run Step 1's rule for the next set:

- **Nothing unticked left** → the last tick just landed: *Every step of plan $ID is ticked — the plan is ready to close. Run `/bp:build-plan-complete $TARGET_NAME $ID`: it checks every sprint PR's review receipt and reconciles the ledger, then opens the plan's PR into `main`.* Name any open PRs into `$PLAN_BRANCH` in the same breath. Launch nothing.
- **A sprint before the set hasn't merged** (a lane still running) → launch nothing yet; the set waits for its last predecessor's tick.
- **The next is a spike** → launch nothing: show it (Step 6) and stop.
- **`## Before the next sprint` isn't `- none`**, or **the next is a checkpoint** → launch nothing: ask — the chores to do first, or *the next is checkpoint <label> — run it?* — and act on the answer through Step 3.
- **Otherwise** → launch the set through Step 1's checks and Step 3 — filed sprints as sprint runs, unfiled ones as planning runs, a second as a lane — **without Step 2's question**: you said this one was done, and the plan's order and its In parallel line already said yes to what follows. Say what launched, links on their own lines.

## Step 6 — A spike: show it, wait, and tick it when you report back

**Show it.** When the next step is a spike (Step 1, or Step 5's launch), launch nothing and print its line plainly — then stop:

> **Spike <n> — <name>** is next, and it's yours to run — nothing is launched for it.
> - **Question:** …
> - **How:** …
> - **Report back:** …
> - **Done when:** …
>
> Tell this thread when it's done: the decision, a link to what you made, and roughly what it cost.

A spike line missing one of the four fields is still shown, with the gap named — *no Report back on this line; `/bp:build-plan-update` adds one* — never invented here.

**Take the report back.** When you tell this thread a spike is done — in your own words, e.g. *"spike 3: went with the card layout, prototype at <url>, about $5"* — read three things from it: **the decision** (what it settled, in a line), **the link** (to the prototype, artifact or write-up), and **the spend** (a dollar estimate — optional). Missing the decision or the link → **one AskUserQuestion** for what's missing (free text through *Other*), and nothing is written until it's answered — never a partial tick. Missing spend → ticked as ` · spend not recorded`; don't ask.

**Is it a fork?** When the report picks one direction **over another** that a later step depends on — *"the card layout, not the table"*, *"Postgres, so Sprint 5 needs a migration"* — write a plan-local ADR before the tick: `${CLAUDE_PLUGIN_ROOT}/templates/adr.md` filled from the report (`status: proposed`, owner as the plan's, today's date; the **Decision** one sentence with no code identifiers; **Why** and **What we gave up** from the report's own reasons — ask once where it gives none, never invent them; **Links** to the spike's link and the plan), written into the plan's folder — `$DOCS/$ID-$SLUG/decisions/YYYY-MM-DD-<slug>.md` — with `version: "new"` (`build-plans.md` §4). A legacy file-shaped plan has no folder: say so and keep the decision on the line only. A report that only confirms the line's direction, or settles nothing a later step depends on, gets none.

**Tick it — one `write_doc` on the plan** (`read_doc` first):

- the line flips `- [ ]` → `- [x]`, its link and spend after the name: `**Spike <n> — <name>** — [<what it is>](<link>) · ~$<x> est.` (or ` · spend not recorded`);
- its four fields replaced by **Left for what follows**: the decision, in a line, and — when written — `the ADR: [<title>](decisions/<file>) (\`proposed\`)`; plus anything the report says a later step must know;
- `last_reviewed:` → today, and under `## Re-plans`: `- YYYY-MM-DD — Ticked Spike <n> — <name>: <the decision>.`

Then Step 5's parts 3 and 4: say what was written (homework line included), and launch what's next. A brief change the decision implies for a later step is a suggestion for `/bp:build-plan-update` — never written here.
