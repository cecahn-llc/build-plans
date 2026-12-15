# Issue Pipeline

The canonical command sequence for taking **one issue** from defined to shipped, and the **signals**
that let each stage know whether to flow on or pause. This is the operational layer — *which command
runs when, what artifact proves a stage is done, and what makes the next stage stop you*. This doc
is the slash-command flow you actually run to chew through issues.

The goal: **chew through issues** with minimal friction. Each stage emits a durable signal; the next
stage reads it and only pauses you at a real decision.

---

## Pipeline at a glance

```
issue-create → issue-start → build → review → pr → clear → (next issue)
                   (branch in place)     └─ diff review ‖ browser pass
```

**Review is one stage with two legs, run concurrently.** `/bp:review` fires the built-in `/code-review`
over the diff *and* the browser-test procedure (`processes/browser-test.md`) over the running app at the same time, against the
same SHA, then compiles one verdict. They answer different questions — *is the code right?* and *does
it do what the issue asked?* — and neither substitutes for the other. Running them in series is what
made the second one not happen.

The browser leg is web-UI-only: on a control-plane / CLI / docs repo `/bp:review` says so in one line and
runs the diff leg alone.

One side branch:

- **Sprint.** `sprint-plan` bundles several issues onto one shared branch → one review → one PR
  (see "Sprint side-branch" below).

**Feedback before code** is *not* a side branch either — it rides the same one. When a change carries
a decision worth the team's eyes (Design / Architecture / Schema / Prompt), the issue body gets a
**Feedback needed** section and a **feedback sub-issue** carrying the artifact. That sub-issue is a
**work item on the parent's branch**, worked as **Phase 0** of the same plan, ahead of any code —
because a PR is too late to ask.

**Children are children; the kind decides what they produce.** A sprint child produces a diff and is
closed by the PR. A feedback child produces an artifact and a decision, is worked first, and is closed
by a human — **never** by the PR. One branch, one plan, one review either way. No machine gate, and
**no command ever comments, `@`-mentions, or names a reviewer**. See
`processes/feedback-before-code.md`.

---

## The core idea: signals are artifacts, not chat

Every stage's completion is recorded in a **durable artifact** — a branch, an assignment, commits,
a PR, a persisted review doc. Never in the conversation. Two consequences:

- **Resumable anywhere.** After a `/clear`, or picking the work up on your phone, the pipeline state
  is reconstructable from git + GitHub. The conversation is disposable scaffolding; the branch, the
  issue, and the local plan/review docs are the state.
- **Stages coordinate without a shared state file.** A command reads the artifacts (via `scripts/stage.sh`)
  to find the current stage, rather than each command re-implementing its own precondition checks.

**Where the artifacts live.** Plans and reviews are *per-branch working artifacts, not documentation* —
they go in the repo's gitignored `tmp/` (`tmp/plans/`, `tmp/reviews/`), never in a vault and **never
through `write_doc`**. That second clause is the one to watch: writing to the docs corpus is now a
single tool call, which makes this easier to get wrong than when it meant finding a checkout and
committing to it. If it is tied to one branch and dies when the PR merges, it is not documentation.
The one that has to outlive the machine — the approved implementation plan — is posted as a
**comment on the issue**, so GitHub holds the durable copy. Sprint plans are GitHub issues outright
(below). The one sprint-shaped thing that *does* go in the corpus is the **build plan** —
`products/<slug>/build-plans/<id>-<slug>/index.md`, owned by its builder and written only by the
build-plan commands (table below) — plus the two things in its folder that outlive a branch:
`ledger.md` (every finding `/bp:review` left unfixed on the plan's branches, reconciled at completion) and `checkpoints/` (what a checkpoint sprint showed
the builder and what they decided). It is the hand-off between sprints: the goal and why, how the work is cut and why,
what each shipped sprint left behind, and a brief for each unfiled one. It links each sprint issue
and never restates the sprint's own plan.

**Not the issue *body*.** The body is what the whole team reads to understand the *problem*; a
technical plan in it is what turned issues into things people scroll past and approve. A comment is
equally durable, is chronological (a re-plan appends instead of needing a section replaced), and
leaves the body as the problem statement it's meant to be. Planning context lives in the issue and
the PR; the docs service holds what outlives them.

**One artifact, one audience.** The duplication that made all of this tiring came from rendering the
same technical content four times. Each artifact now has exactly one reader and one job:

| Artifact | Written for | Its job |
|---|---|---|
| Issue body | the whole team — technical enough to act on | the problem, the shape of the fix and what it lands on, what we ruled out, the case against, what done looks like |
| `tmp/plans/<n>-slug.md` | you + Claude | the full technical plan |
| Plan comment on the issue | the team | plain-language plan; technical detail folded into `<details>` |
| PR body | a novice tester | what changed in plain terms, the Loom demo, how to verify it |

If you're writing the same paragraph into two of these, one of them is wrong.

**Operating rule:** *proceed silently when the stage's signal is satisfied and no decision is
required; pause only at a real gate* — a missing/stale review before a PR, an ambiguous branch
state, or a sprint's single-branch merge risk.

---

## Stage table

| Stage | Producer command | Completion signal (durable artifact) | Gate into the next stage |
|---|---|---|---|
| **Define** | `/bp:issue-create` | issue exists | proceed |
| **Start** | `/bp:issue-start` | branch `{n}-slug` exists; issue assigned to whoever started it; plan at `tmp/plans/{n}-slug.md` **and** posted as an issue comment — or, for a sprint issue, written into its body; **Phase 0 feedback** in the plan (+ any feedback sub-issue opened) if the issue needs it | proceed |
| **Build** | manual + `/bp:commit` | commits on `<base>..HEAD` — the base is `main`, or the plan branch for a sprint filed into a build plan (label `plan-<id>`) | nudge if no current review |
| **Review** *(two legs, concurrent)* | `/bp:review` | review doc at `tmp/reviews/<branch>.md` with `reviewed_sha == HEAD`, carrying a verdict per acceptance criterion and the policy counts (`findings_raised`, `new_classes`, `criteria_short`); **and** (web UI only) evidence doc at `tmp/browser-tests/<branch>.md` with `tested_sha == HEAD`, a labelled screenshot per criterion, R2 URLs recorded; **plus** a `fix: apply review findings` commit when anything was auto-fixed | — |
| **PR** | `/bp:pr` | PR open or merged | **warn** if review missing/stale; **draft** if no Loom |
| **Clear** | `/clear` | new conversation; next `/bp:issue-start` detects the merged branch | — |

`scripts/stage.sh` reads these artifacts and reports `STAGE_CURRENT` (`define`/`start`/`build`/
`review`/`pr`/`done`) plus a suggested `STAGE_GATE` (`proceed`/`warn` — `warn` means built work isn't covered by a current review). Pipeline commands
call it at the top instead of re-deriving state. It also reports the base every range is measured against — `STAGE_BASE` (a ref), `STAGE_BASE_BRANCH` (the bare name `/bp:pr` targets), `STAGE_MERGE_BASE` — and the plan the issue belongs to, if any (`STAGE_PLAN_ID`, `STAGE_PLAN_BRANCH`, from the `plan-<id>` label); `--base <ref>` overrides the base for a branch cut from another branch, and with no label and no flag a branch whose open PR targets another branch is measured against that branch (`STAGE_BASE_SOURCE` says which: `flag · review · plan · pr · main`). **The route stop is one signal:** `STAGE_ROUTE_OK=1` or stop and print `STAGE_ROUTE_STOP` — the route unknown (a failed label lookup, or `stage.sh` dying before it got that far, reported from its EXIT trap) or a labelled issue whose plan branch isn't on origin; every caller prints that one message. **One stage read per command:** a command's first read is `stage.sh --refresh`, which writes the work tree's gitignored `tmp/stage.env`; later steps read `--cache`, reused while the branch, HEAD, the review and browser docs and the origin refs are unchanged (30 minutes at most); a step that changes a fact — the PR now exists — reads `--refresh` again. The browser evidence is a **side signal**, not a
`STAGE_CURRENT` value — `stage.sh` exposes `STAGE_HAS_BROWSER` / `STAGE_BROWSER_FRESH` (freshness by
`tested_sha`, same shape as the review doc) and `/bp:pr` consumes them as a warn. A repo with no web
surface simply never has one, and nothing nags about its absence.

**Open feedback sub-issues are a side signal too.** `stage.sh` exposes `STAGE_FEEDBACK_OPEN` (a count)
and `STAGE_FEEDBACK_LIST` — the issue's `feedback`-labelled sub-issues that are still open. **Closing
one is the signal its decision settled**, so `/bp:issue-start` prompts to get them closed before the code
steps, and `/bp:commit` and `/bp:pr` mention any left open in a single line. All-closed means the subject is
finished and nothing asks again. Never a block. See `processes/feedback-before-code.md`.

---

## Which command writes which doc

The docs corpus has a fixed shape and an authority rule — `processes/docs-service.md` — and the
churn it replaced had one engine: issues that *declared* five docs, so five docs got narrated at PR
time. The pipeline now has a restricted vocabulary. **Nothing is written that the table doesn't name.**

| Command | Reads for context | Writes |
|---|---|---|
| `/bp:issue-create` | — | **nothing** |
| `/bp:issue-start` | the plan folder, on a sprint of a build plan | **nothing in the corpus** — never a roadmap or build-plan edit |
| `/bp:sprint-plan` | roadmap, the active build plan | **nothing in the corpus** — the sprint issue is the plan; the planning run that filed it records its number on the build plan |
| `/bp:build-plan-create` | roadmap, architecture, accepted ADRs, the quality policy, GitHub | the plan **folder** `build-plans/<id>-<slug>/` from `templates/build-plan.md` and `templates/plan-ledger.md`, drafted from a brief with the next `id:`; the plan branch (`<prefix><id>-<slug>`, `plan/` by default) and the label `plan-<id>`; its line in `build-plans/index.md` and the Plan cell of the roadmap's Now row |
| `/bp:build-plan-update` | the plan folder | the plan's `index.md` — its shape, sprints, checkpoints and holds — plus a dated re-plan line; never a tick |
| `/bp:build-plan` | the plan folder, GitHub | runs the plan from its main thread: launches sprints, each in its own thread (an unfiled one as a planning run, which files it, records its number and labels it); ticks each sprint that merges into the plan branch, recording what it left behind and its spend; shows a spike and waits for the builder's report-back, which ticks it; when every step is ticked, points at `/bp:build-plan-complete` |
| `/bp:build-plan-complete` | the plan folder, the ledger, the quality policy, the roadmap, GitHub | reconciles the ledger — patterns across sprints proposed as issues, policy rows or roadmap lines, each written only on a yes, every answer (or the skip) recorded in the ledger; then opens the plan's PR to `main`, promotes the surviving plan ADRs into the product's `decisions/`, sets `status: archived` and clears the roadmap link |
| a **checkpoint** (run by `/bp:build-plan`, or by hand) | the plan folder | `build-plans/<id>-<slug>/checkpoints/YYYY-MM-DD-<slug>.md` from `templates/checkpoint.md` — the scenario trial's design (approved before it runs), what happened, the options, the recommended default; the builder writes the decision and flips it to `answered` |
| `/bp:review` | `quality-policy.md`, the plan's `ledger.md` | on a plan branch, a row in the plan's `ledger.md` for every finding it doesn't fix — deferred, escalated, raised, nits, pre-existing, follow-ups (`review-by-policy.md` §4). Nothing else; the report stays in `tmp/` |
| `/bp:commit`, `/bp:pr` | — | nothing |

The roadmap — objective, key results, the Now and Next tables — is written by the human; the only
command edit is the Plan link on a Now row (`/bp:build-plan-create` fills it, `/bp:build-plan-complete`
clears it at completion) — plus a line `/bp:build-plan-complete`'s reconcile proposes and the builder
accepts word for word. Nobody declares the roadmap or a build plan on an issue — they are written
by the human and the build-plan commands, or not at all. Every doc written here
follows `processes/docs-service.md`'s "Write for a scan, not a read". A Prompt feedback area's doc is a **research round**: `research/prompts/YYYY-MM-DD-<slug>.md`
(`templates/prompt-doc.md`, the research header), written in Phase 0 of the plan by the author,
listed in `research/index.md`, frozen from the day it is written; the decision it yields is an ADR
only if it crosses the threshold.
Research is never edited by anything; a new finding is a new dated doc. `move_doc` and
`delete_doc` are not in this table because no command calls them.

In one line: **code is the source of truth for what *is*; docs for *why* and *what's next*** — when
they disagree about what exists, the plan fixes the doc in the PR, never the code.

---

## Stages in detail

### Define — `/bp:issue-create`
Shape the work into a clear, actionable issue — **written so the whole team can argue with it.**
Every issue uses one lean body template; there are no `kind:*` labels. The only classification is
whether the change carries a decision the team should weigh in on **before code** (Design /
Architecture / Schema / Prompt) — asked conversationally and, if it applies, written into the body as
a **Feedback needed** section saying what's being decided and how the author is getting feedback on
it. Usually that comes with a feedback sub-issue carrying the artifact. See
`processes/feedback-before-code.md`.

**Technical enough to act on, not so specific it pre-empts the plan.** The body says what will be
different — which surfaces the change lands on (infrastructure / data / prompts / UX, where `none` is
a real answer) and what else has to move. It does *not* carry implementation steps: no file paths, no
function names. The plan comes at Start and lands as a comment — except on a **sprint issue**, whose body already is the batch's plan: the implementation plan goes into that body, under the batch, and no plan comment is posted.

This line moved. It used to read "non-technical", and that over-corrected: an issue with no technical
substance can't be acted on by an engineer *or* rejected by a stakeholder, because there's nothing
concrete enough to disagree with — which produced the rubber-stamping the rule was written to prevent.
The **solution sketch is now required** (an image strengthens it but no longer gates it; an unsettled
visual design is a **Design feedback area**), and two sections record what used to evaporate in
conversation: **Considered and eliminated** and **Devil's advocate**. The **job story is optional** —
written when there's a real trigger, omitted when there isn't.

**Titles name the change, in the imperative.** Not the symptom — the title is scanned in a list and
becomes the branch name and usually the PR title. Bugs keep their symptom; investigation stays
verb-first. Failing to write one flags an unsettled solution sketch.

**Signal:** the issue exists.
**Gate:** none — flow straight to Start.

### Start — `/bp:issue-start`
**Branch in place by default.** A worktree is a *filesystem/parallelism* tool — reach for it only
when two branches must be live at once (a long build/dev-server on one while you start another).
Serial work doesn't need one; branch in the repo's main working tree.

- In the target repo → assess branch state and branch here.
- From the hub, targeting another repo → open that repo's main working tree and branch there
  (`/bp:issue-start` resolves it); `/bp:worktree-start` is the opt-in escape hatch for parallel work.

**Pulling main also means catching the dev database up.** git syncs code and nothing else, so a
teammate's migration arrives as a file that never reaches your schema — and the gap compounds until
something unrelated breaks. Every command that brings `origin` into a work tree (`/bp:latest`,
`/bp:worktree-start`, and the pull here) probes the DB and offers to apply what's missing.
It's an offer, never automatic, and never blocks starting the issue. See `processes/db-sync.md`.

**The plan is written once, here** — not at Define, not at sprint-plan time, not again at PR. It
opens with what a non-engineer approves (*in plain terms* → *how this closes the issue*, a table
mapping every acceptance criterion → *what you'll see change* → *risks and non-goals*) and folds the
file-level detail into a `<details>` block underneath. A plan that opens with a list of files gets
rubber-stamped, because the person reading it has no way in. **If the issue needs feedback on
anything, getting it is Phase 0 of the plan** — the artifact produced, put into the feedback sub-issue,
and shared *by the author*, sequenced ahead of every code step. Nothing is commented or announced
automatically. Template: `templates/plan.md`.

A plan never edits the roadmap or a build plan — ticking a shipped sprint and re-planning
belong to the plan's main thread (`/bp:build-plan`, which ticks a merged sprint) and the builder (`/bp:build-plan-update`).

**Signal:** the issue branch `{n}-slug` exists, the issue is
assigned to the person who started it, and the plan
is written to `tmp/plans/{n}-slug.md` *and* posted as a **comment** on the issue. **Gate:** none
normally; pause only when the current branch state is ambiguous (see Start's own decision tree).

Pointed at a **sprint issue** (an issue with sub-issues), Start branches once off the parent and plans
the whole batch in one pass — see "Sprint side-branch" below.

### Build — manual + `/bp:commit`
Implement against the plan. `/bp:commit` is local + frequent (the guarded path to the remote is `/bp:pr`).
**Signal:** commits on `<base>..HEAD` — `main`, or the plan branch for a sprint carrying `plan-<id>`. **Gate:** `/bp:commit` *nudges* (one line) if no current review
covers the changes — it does not block; full review per local commit is too heavy.

### Review — `/bp:review` *(two legs, concurrent)*
The whole pre-PR check. `/bp:review` commits any pending work, pins a SHA, then runs both legs at once:

- **Diff review** — the built-in `/code-review` in the main loop. *Is the code right?*
- **Browser pass** — the browser-test procedure (`processes/browser-test.md`) in a background subagent, against a dev server the
  orchestrator brought up (so the URL reaches the user immediately, and the server outlives the run).
  *Does it do what the issue asked?* Drives a real browser (Playwright MCP) through each acceptance
  criterion, captures **one labelled screenshot per criterion**, and — with `capabilities.screenshots: r2`
  — **uploads them to Cloudflare R2 at capture time**, so they're clickable the moment the run ends and
  `/bp:pr` embeds them without re-uploading (`local` keeps them on disk; `none` records a text receipt). Anything it can't reach unattended (a login wall, an external service) is reported
  **not covered** with the reason — never silently skipped, never reported as passing. It's
  **auth-agnostic**: it drives whatever session it's given and never logs in itself.

Then it **compiles** — cross-referencing the two, folding in what only the browser saw (console
errors, 500s), and naming the criteria *neither* leg established. That coverage gap is usually the
most useful line in the report.

**It also fixes the obvious things.** Findings that are mechanical, confined to the diff's own files,
have exactly one correct form, change nothing a user or caller would notice, and need no new test get
**applied automatically** and committed separately as `fix: apply review findings` — then verified
with the repo's typecheck/lint, and reverted if they broke it. Everything else is *raised*, not
guessed at: ambiguity is the signal to leave it alone. `--no-fix` turns it off; `--fix-all` hands
everything to `/code-review --fix`.

On a repo with **no web surface** the browser leg says so in one line and doesn't run.
`--no-browser` skips it explicitly.

**Signal:** `tmp/reviews/<branch>.md` with `reviewed_sha == HEAD`, and (web UI only)
`tmp/browser-tests/<branch>.md` with `tested_sha == HEAD` plus the screenshots and their URLs. Both
gitignored, per-worktree — the diff and the app being tested live in that work tree. Moving past the
recorded SHA marks them stale.

**`/bp:review` stamps its docs *after* its own fix commit**, so a run that auto-fixed still leaves both
signals current — it doesn't stale itself. The screenshots are the subtle case: when the fixes touched
nothing the UI renders, the doc records `tested_sha` at the post-fix HEAD *and* `evidence_sha` at the
SHA the pictures were actually shot at, with the Notes saying why the gap is safe. When the fixes did
touch rendered code, the criteria are re-driven and both SHAs move together; when they can't be,
`tested_sha` stays put and `/bp:pr` warns honestly. A stamp is never moved onto a commit nobody checked.
**Gate:** `/bp:pr` **warns** on a missing/stale review, and separately on stale evidence. The browser
pass does **not** replace the Loom — that's a narrated walkthrough; this is unnarrated mechanical
proof, and both stand.

### PR — `/bp:pr`
Syncs the base into the branch — `origin/main`, or the plan branch for a sprint filed into a build plan — then pushes/creates the PR. A sprint of a plan opens its PR **into the plan branch** and says *Part of #n*, because GitHub ignores closing keywords on a PR into a non-default branch; the issues are closed when the sprint merges into the plan branch — by the repo's close-on-merge workflow, however it was merged (`processes/build-plans.md` §7). The route is per issue, fixed by the `plan-<id>` label when the sprint is filed — an issue without it goes to `main` exactly as before. The body is written **for whoever
has to test it** — plain-language "what this does", a Loom demo, before/after screenshots, a preview
URL, and the issue's acceptance criteria quoted as a test checklist. Technical detail goes under
"Notes for reviewers" at the bottom; the plan is *not* re-narrated, it's already on the issue.
Template: `templates/pr-body.md`.

**Two gates:**

- **Review** — before pushing, check for a *current* review doc; if missing or stale,
  **warn** and suggest `/bp:review` first. Warning-style; the user can override.
- **Loom** (*conditional*) — no Loom URL means the PR is created **as a draft** with the Demo
  section stubbed, and `/bp:pr` won't mark it ready until the URL lands. A real gate, not a warning:
  a demo you can talk over is what makes work verifiable by someone who didn't build it, and
  "I'll record it after" is how it never gets recorded.

  It fires only when **both** are true: the repo has a user-visible surface (`registry.json`'s
  `demo: required` — nothing else about a repo predicts this, so it's per-repo), **and** the change is
  user-visible — judged conversationally from the issue and the diff (a Design feedback area is a definite
  yes; a refactor, a dependency bump, or a prompt change with nothing to show is a no). A control-plane
  repo, a docs repo, or a dependency bump gets an ordinary PR with no Demo section at all. Absent or
  unregistered → `none`; never gate a repo nobody classified.

### Clear — `/clear`
The issue boundary. Once the PR is up (or merged), `/clear` resets the conversation for the next
issue. It runs from Remote Control and preserves the session's permission mode (e.g. bypass) and the
remote link — only the conversation context is cleared. Resuming later means `/bp:issue-start` on the
branch, which rehydrates from the durable artifacts. **New issue = new session.**

---

## Sprint side-branch

When several issues are better delivered together, `/bp:sprint-plan` is the fork off the serial loop. It
does **not** produce a plan document: it opens a **sprint issue** whose body is the plan (scope,
ordered issue list, cross-issue analysis, single-branch decision, resolved questions, execution
notes) and attaches the batch to it as **sub-issues** via GitHub's sub-issue API. Approval happens
*before* the issue is created, so there's no separate draft/approved lifecycle to track. It writes
nothing to the corpus. The sprint belongs to a **build plan** — the planning run that filed it
records its issue number on the plan's checklist, and `/bp:build-plan` ticks it once it merges. The issue is the plan
for one sprint; the build plan spans the phase.

From there the normal pipeline handles it — there is no `/sprint-start`. `/bp:issue-start <sprint-issue#>`
sees the sub-issues, branches once as `{parent}-slug`, assigns the parent and every child to
whoever started it, and plans **once** across the whole batch in the parent's stated order. Build all of it
on that one branch; a single Review and a single PR (with `Closes #N` for the parent and every child on the main route; on the plan route the PR targets the plan branch and says `Part of #N`, and the issues close when it merges there)
covers the lot. Blockers hit mid-flight are **comments on the sprint issue**.

Before committing to a sprint, `processes/sprint-planning.md`'s single-branch risk gate must get an
explicit decision (merge coupling, migration ordering, oversized diff, independent-shipping needs).
Everything else — signals, the review gate, `/clear` at the end — works the same.

---

## How commands consume this

Pipeline commands (`/bp:issue-create`, `/bp:issue-start`, `/bp:review`,
`/bp:commit`, `/bp:pr`) open by resolving their pipeline position with `scripts/stage.sh`, then act on
the operating rule above: flow on when the signal is satisfied, pause only at a gate. They reference
this doc rather than restating the stage logic inline.

**The unattended rule.** Under `CC_UNATTENDED=1` (a sprint run by the plan runner), a command's
AskUserQuestion with a *(Recommended)* option takes it; one without — or any one-way door — is asked of
the builder in the sprint's own thread, with AskUserQuestion and the link to what it's about on the last
line — `processes/unattended-runs.md` §4. Two stages change shape too: `/bp:issue-start` posts the plan and
stops for approval (no plan mode — the ask comes in the thread), and `/bp:review` asks the builder to test as
its browser pass starts, so `/bp:pr` waits for their "tested". Nothing
goes on the issue about any of it. Nothing changes when a person runs the command.

Two companions carry the parts that aren't stage logic:

- **`processes/feedback-before-code.md`** — whether an issue carries a decision the team should weigh
  in on (Design / Architecture / Schema / Prompt), which gets a **Feedback needed** section, a
  **feedback sub-issue** holding the artifact, and Phase 0 of the plan. Also the two standing rules:
  nothing notifies anyone automatically, and we never name a reviewer. Read by `/bp:issue-create`,
  `/bp:issue-start`, `/bp:sprint-plan`, `/bp:pr`.
- **`templates/`** — the actual shapes. Pipeline: `issue.md`, `feedback-issue.md`, `plan.md`,
  `pr-body.md`, `sprint-issue.md`; `prompt-doc.md` is a research round at
  `research/prompts/YYYY-MM-DD-<slug>.md`. The build plan's, filled by the commands in the table
  above: `build-plan.md`, `build-plans-index.md`, `adr.md`, `decisions-index.md`. Commands fill a template rather than inlining a format, so the
  format changes in one place.
