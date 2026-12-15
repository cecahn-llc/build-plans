# Build Plans

The contract the four build-plan commands share — `/bp:build-plan-create`, `/bp:build-plan-update`,
`/bp:build-plan`, `/bp:build-plan-complete` — and that `/bp:build-plan` runs sprints under. Each command references the sections here by number instead of restating
them, the way `/bp:review` references `review-by-policy.md`. What a build plan *is* and where it sits
among the other docs: `processes/issue-pipeline.md` (which command writes which doc) and
`processes/docs-service.md` (the read/write and move contracts).

---

## 1. What a build plan is, and where it lives

A **build plan** is the doc a builder owns for one phase of work, and the hand-off between its
sprints: everything a model needs to write the **next** sprint without the conversation that shaped
the last one. It holds the goal and why (ideally a roadmap feature row), how the work is cut and why,
the rules every sprint holds to, what must happen before the next sprint, a checklist of **steps** —
sprints, spikes and checkpoints in one number sequence (§2): shipped ones with what they left for what
follows and what they cost, unfiled sprints with the brief `/bp:sprint-plan` starts from, spikes with what
the builder tries and brings back, checkpoints with what the builder will see and decide — and dated
re-plan lines.

It lives in the docs service as a **folder**, `build-plans/<id>-<slug>/` in the product's docs home:

| In the folder | Holds | Written by |
|---|---|---|
| `index.md` | the plan (`${CLAUDE_PLUGIN_ROOT}/templates/build-plan.md`) | `/bp:build-plan-create` opens it; `/bp:build-plan-update` reshapes it; `/bp:build-plan` ticks it and its planning runs record the sprints they file; `/bp:build-plan-complete` archives it |
| `ledger.md` | plan-local review rules; every finding `/bp:review` didn't fix, by kind; the reconcile's outcomes (`templates/plan-ledger.md`) | `/bp:build-plan-create` creates it; `/bp:review` and the human fill it; `/bp:build-plan-complete` reconciles it, then archives it |
| `checkpoints/YYYY-MM-DD-<slug>.md` | one doc per checkpoint (`templates/checkpoint.md`) | the checkpoint's session (§8), run by `/bp:build-plan` — or by hand, the same way |
| `decisions/YYYY-MM-DD-<slug>.md` | plan-local ADRs — `proposed`, binding inside the plan, promoted or dropped when the plan completes | `/bp:build-plan-create`, for the rules the brief settles; `/bp:issue-start` on a sprint of the plan |

Each plan has a **branch**, `<prefix><id>-<slug>` on origin, that its sprints branch from and merge to,
and a **label**, `plan-<id>`, on every sprint filed into it — the label is what routes a sprint onto
the plan branch. A project with a registry `environments` block also gives each plan its own
**preview** — a Worker and a database named `<project>-plan-<id>` — created when it opens and deleted
when it completes (§8). Older plans are single files, `build-plans/YYYY-MM-<slug>.md`;
every command reads both shapes and never converts one. The folder is listed in
`build-plans/index.md` (`templates/build-plans-index.md`). The sprint issue is the plan for *one*
sprint; the build plan holds what comes before a sprint is filed (its brief) and after it ships (what
it left), never the sprint's own plan.

**The branch prefix** is the registry's `plan_branch_prefix` — `plan/` when it's unset, which is every
repo unless it says otherwise. A repo whose own CI keys on a branch convention (feature environments that
deploy only `feature--*`, say) sets e.g. `feature--plan-`, so its plan branches are `feature--plan-<id>-<slug>`.
It is a prefix, never a free-form name: the id is read straight after it, and a branch is a plan branch
only as `<prefix><digits>-…` — so `feature--something` never routes or closes anything. Everything that
names, finds or recognises one goes through `scripts/plan-branch.sh`; `target.sh` refuses a prefix that
isn't a plain ref-safe string containing `plan` and ending in `/` or `-` — the marker is what keeps a
prefix like `feature--` from reading the repo's own `feature--593-foo` as plan 593. **Change it only while the repo has no active plan.**
Lookup, routing, the plan merge and close-on-merge all know one prefix, so an open plan's branch under
the old one would read as missing and its merges would close nothing. Then update the repo's close-on-merge
workflow to match (§7).

**These four commands are the only things that write build plans**, and between them they write
exactly: the plan folder (`index.md`, `ledger.md` and any plan ADRs the brief settles at create;
`index.md` after that), the build-plans index, the **Plan cell of one Now row** on the roadmap, and —
at completion only, by `/bp:build-plan-complete`:

- the ledger's `## Reconcile` lines (one outcome per pattern, or the skip) and its status;
- the issues it files from the ledger — each behind a yes;
- **a quality-policy row or a roadmap line it proposes — each behind its own yes to that exact text**, never edited or added to after the yes;
- a plan decision's status and its line in the product's `decisions/index.md`.

The roadmap is the human's — apart from the Plan cell and a line completion proposed and the builder
accepted word for word, nothing on it changes, ever.

| Command | Job |
|---|---|
| `/bp:build-plan-create [project] "<brief>"` | opens a plan from a brief — the folder, the branch, the label |
| `/bp:build-plan-update [project] <id> [what changed]` | changes the plan itself — shape, sprints, checkpoints, holds — never ticks |
| `/bp:build-plan-complete [project] <id>` | **completion** — reconciles the ledger (bypassable, the bypass recorded), then the plan's PR into `main`, its decisions promoted or dropped, its preview deleted, the folder archived |
| `/bp:build-plan [project] [<id>]` | reads where the plan is and does the next thing, from its main thread: the next sprint or set, each in its own thread (an unfiled one as a **planning run**, which files it, records its number and labels it), a checkpoint written by its session (§8), a spike shown and waited on until the builder reports back. When the builder says a step is done — or whenever it runs — it **ticks** each sprint merged into the plan branch — what it left behind, its spend, new chores — and launches the next set; when every step is ticked, it says the plan is ready for `/bp:build-plan-complete`. No id → the project's only active plan, asking only when there are several. |

## 2. Rules that hold in every command

- **Never tick on your own.** GitHub *proposes* a tick; the builder confirms it. A sprint issue can close without its PR merging, or a PR can merge with follow-ups still open.
- **Write nothing before the builder confirms** — every write sits behind an explicit yes.
- **On the roadmap, only the Plan cell.** No other cell, row, heading or frontmatter field — except the one line a completion reconcile proposes and the builder accepts as written (§1).
- **Enough to pick up, never a retelling.** Test every line against: *would the model writing the next sprint get it wrong without this?* Keep the reasoning behind the cuts, the prerequisites, the facts a shipped sprint left behind; drop history GitHub already holds. Bullets, one fact each; link issues, PRs and ADRs for detail. Never copy a sprint issue's body in, and once a sprint is filed its brief shrinks to the Aim line and the link.
- **A plan's steps are sprints, spikes and checkpoints, numbered in one sequence**: `**Sprint <n> — <name>**`, `**Spike <n> — <name>**`, `**Checkpoint <n> — <name>**`, from 1 in plan order — the number is the step's place, the kind says what to do with it. A step split or inserted later takes a letter (4a, 4b; 5b after 5) so later numbers never shift; a dropped step's number is never reused. Each kind's unticked line carries its own fields:
  - **Sprint** — its own thread through the full pipeline, ending in the builder's test. Unfiled: **Aim**, **Candidates**, **First**, **Done when**; filed: the **Aim** and the issue link.
  - **Spike** — the builder runs it elsewhere (a prototype, often another repo) and reports back; nothing is launched, filed, labelled or branched for it. **Question** (what it settles), **How** (what kind of prototype or artifact, and where), **Report back** (the output it must return), **Done when**. The plan waits on it like any step.
  - **Checkpoint** — a scenario trial: an agent plays users through what's built, in its own thread (§8). **Learn** (the one question), **Trial** (the rough method — who is played, how many runs, what's counted; the run designs it in full and has it approved before playing anything), an optional **Homework** (what the builder owes before it runs — named one step early), **Done when:** answered. It's never filed: the line ends at its name until its run designs it, then links its doc.
  - **Older plans are read as they are:** `**Sprint <n> (checkpoint) — <name>**` means a checkpoint, and a checkpoint's **I'll see** / **I'll decide** mean **Trial** / **Learn** (its `— not filed yet` is replaced by the doc link). No command converts one.
- **A ticked step shows its spend** (recorded, never capped), last on the ticked line: a sprint reads `— [#<n>](<url>) · [PR #<pr>](<url>) · $<dollars>`, the dollars from its merged PR's run numbers (the `**Dollars:**` line the runner appends when a live run finishes); ` · ~$<dollars> est.` for a spike, the builder's estimate at report-back; ` · spend not recorded` when there's none. A checkpoint, and a line ticked before this rule, carries none. Completion totals them (`/bp:build-plan-complete`).
- **No standing open-questions list.** A choice a sprint must make is settled at its `/bp:sprint-plan`.
- **A sprint is labelled when it is filed, never after.** `plan-<id>` goes on a sprint at the moment a command records its number (`create` for ones the brief names, a planning run when it files one). An older sprint without the label stays on the main route — say so, don't label it.
- **An archived plan is frozen.** Never edit one. The plan folder stays in `build-plans/` for good; the one `move_doc` these commands ever make is completion's promotion of a plan decision, and none of them calls `delete_doc`.
- **Never write any other doc** — not architecture, not a product ADR, not research, not the quality policy. The only exceptions are completion's (§1): a plan decision's `status` line and its line in the product's `decisions/index.md`, and — **proposed, shown verbatim, and written only on a yes to that exact change** — a quality-policy row or a roadmap line from the reconcile. If the conversation turns up a change for anything else, say so and leave it.
- **Completion reconciles before it closes.** `/bp:build-plan-complete` reads the ledger first — patterns across sprints, fired revisit triggers — and proposes issues, policy rows and roadmap lines, one question each. Every answer, yes or no, is written to the ledger's `## Reconcile` section as it's given. The builder may skip the whole reconcile; the skip is written there too — who, and when — and completion carries on.

## 3. Resolve the target

The first whitespace-delimited token of `$ARGUMENTS` *may* be a registered project name; what's left
is the command's own argument (`$REST` — a brief, an id, an id and a note, or nothing):

```bash
SCRIPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/scripts"; eval "$("$SCRIPTS/config.sh")"
# cut, not awk '{print $1}' — Claude Code substitutes positional args into a command body,
# so with more than one argument a literal $1 here arrives as the SECOND argument word.
FIRST="$(printf '%s' "$ARGUMENTS" | tr -s '[:blank:]' ' ' | sed 's/^ //' | cut -d' ' -f1)"
if [ -n "$FIRST" ] && "$SCRIPTS/target.sh" --list | grep -qxF "$FIRST"; then
  T="$("$SCRIPTS/target.sh" "$FIRST")" && eval "$T"   # explicit target; the rest is the argument
  REST="$(printf '%s' "$ARGUMENTS" | tr -s '[:blank:]' ' ' | sed 's/^ //' | cut -s -d' ' -f2-)"
else
  # Capture first: `eval "$(cmd)" || …` tests eval's status (0 on empty input), never cmd's.
  T="$("$SCRIPTS/target.sh")" || { "$SCRIPTS/target.sh" --list; exit 2; }  # resolve from cwd
  eval "$T"
  REST="$ARGUMENTS"
fi
REST="$(printf '%s' "$REST" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
# Relative doc paths. Empty TARGET_DOCS_PATH (the fs backend, or a bare docs://org home) must not
# produce "/build-plans" — an absolute path from the filesystem root.
PREFIX="${TARGET_DOCS_PATH:+$TARGET_DOCS_PATH/}"
DOCS="${PREFIX}build-plans"       # e.g. products/my-app/build-plans
ROADMAP="${PREFIX}roadmap.md"
POLICY="${PREFIX}quality-policy.md"
echo "target=$TARGET_NAME repo=$TARGET_REPO backend=$TARGET_DOCS_BACKEND server=$TARGET_DOCS_SERVER org=$TARGET_DOCS_ORG path=$TARGET_DOCS_PATH rest=$(printf '%s' "$REST" | cut -c1-80)"
```

If the resolver exits non-zero, show the project list and ask which one. Each command then reads
`$REST` its own way — that parse is the one thing not shared.

## 4. Where the docs are, and how they are written

**The backend.** On the `mcp` backend, call `list_tree` / `read_doc` / `write_doc` / `move_doc` on
`$TARGET_DOCS_SERVER` at `$DOCS/…`, `$ROADMAP` and `$POLICY`. If the server isn't connected, **say so
and stop** — there is no filesystem fallback. On the `fs` backend (a registry holding a plain path —
how it works without a docs service), read and write `$TARGET_DOCS_HOME/$DOCS/…` and the rest
as files with Read/Bash instead, and a move is a `git mv`-style rename done with Bash; everything else
is identical. `$TARGET_DOCS_SERVER` is empty there, so never call it.

**The read/write contract** (`processes/docs-service.md`, applied to every write):

- The document is everything **after** the `<<<BODY` line of a `read_doc` reply, frontmatter included. Never echo the header back.
- `read_doc` **immediately before** each `write_doc` or `move_doc`, not at the start of the turn, and pass its `version` token.
- On `CONFLICT`: `read_doc` again, re-apply **only this command's change** to the current body, and write again. Never resend a body built from the stale read.
- `write_doc` takes the **complete** body. Change the lines you mean to change and leave every other byte as it was.
- `move_doc` **rewrites nothing**: its reply lists every relative link the move broke, in other docs and in the moved doc. The move isn't finished until each one is fixed — `read_doc` → `write_doc` on every doc the reply names, in the same sitting.

**Citing docs to the human:** by the reader URL your docs service gives each doc, or its repo path when docs live in the repo. A folder's URL is its `index.md` without the filename.

**GitHub and git.** `$TARGET_REPO` is needed for every `gh` call. **Never run `gh … -R "$TARGET_REPO"`
with it empty** — gh treats `-R ""` as unset and silently answers from the cwd's repo, linking the
wrong project's issue. A **doc-only registry entry** (no repo) still gets every command: say once that
GitHub and git can't be used, skip every `gh` and `git` step (the what-shipped check, the label and
branch at create, the PR at completion), treat every sprint as unverified so the builder ticks by
hand, take sprint issue numbers and URLs as the builder gives them, and still do all the corpus work.

## 5. Load the plans

`list_tree` `$DOCS` with `include_archived: true` — archived plans count for ids and must be findable.
Plans come in two shapes, and both count:

- **A folder** `<id>-<slug>/` — the plan is its `index.md`. The folder's other entries — `ledger.md`, anything under `checkpoints/` or `decisions/` — belong to the plan and are not plans: never list them as plans, never read them for an `id`.
- **A file** `YYYY-MM-<slug>.md` — the older shape. Read and picked up the same way; never converted.

For every plan — each folder's `index.md`, each legacy file — except `build-plans/index.md` itself,
`read_doc` it and parse its frontmatter: `id`, `title`, `status`, `owner`. Keep with each: its path,
its version, its **home** (the folder, or the file itself for the legacy shape) and its **slug** — the
folder name minus the leading `<id>-`, or the filename minus `YYYY-MM-` and `.md`. Later steps need
all four. Product folders hold a handful of plans, so reading each one is cheap and is the only way to
get ids right.

- An empty or missing `build-plans/` folder means no plans. If `build-plans/index.md` itself is missing, the product predates the doc spine. Say so, and offer to create the index from `${CLAUDE_PLUGIN_ROOT}/templates/build-plans-index.md` (strip its leading comment, `owner` = the roadmap's owner, today's `last_reviewed`) before anything writes into it.
- A plan with no `id:` is malformed. Name it, leave it alone, and treat its title's `N - ` prefix as reserved when computing the next id, so ids are never reused.

## 6. Find a plan by id, and resolve its branch

**Find it** by the frontmatter `id` field — never the title or filename, so a retitle never breaks it.
No match → list the ids that exist and stop. `status: archived` → say it's frozen, cite it, and stop
(`/bp:build-plan` and `/bp:build-plan-complete` say it's already complete). Set `SLUG` and `HOME` from §5.

**Resolve the branch** (repo targets only): the first ref on origin matching the id, else the name the
plan would have. Nothing local is ever created or checked out. The lookup lives in one place,
`scripts/plan-branch.sh`, which every script that needs it sources.

```bash
eval "$("$SCRIPTS/target.sh" "$TARGET_NAME")"   # a fresh shell: the plan-branch prefix comes with the target
git -C "$TARGET_PATH" fetch origin --quiet
. "$SCRIPTS/plan-branch.sh"; PLAN_BRANCH="$(plan_branch_ref "$TARGET_PATH" "$ID")"
PLAN_BRANCH="${PLAN_BRANCH:-$(plan_branch_name "$ID" "$SLUG")}"
ON_ORIGIN="$(git -C "$TARGET_PATH" ls-remote --heads origin "$PLAN_BRANCH" | cut -f2)"   # empty: no such branch on origin
echo "plan_branch=$PLAN_BRANCH on_origin=${ON_ORIGIN:+yes}"
```

A legacy file-shaped plan usually has no branch; that's fine — its sprints went the main route, and
completion says so when it gets there.

**Is the plan already merged?** When `$ON_ORIGIN` is empty, ask that before anything else:
`gh pr list -R "$TARGET_REPO" --head "$PLAN_BRANCH" --base main --state merged --json number`. A hit
means the branch is correctly gone — GitHub deletes merged heads — so **skip the guard below**, say so,
and carry on: with no `- [ ]` left, `/bp:build-plan-complete` finishes the completion; with sprints still
open the plan merged early, and each of those keeps a label with nowhere to route — it loses its
`plan-<id>` label and finishes on the main route, or `/bp:build-plan-update` drops it. Only with no such
PR does the guard apply.

**Branch missing on an active plan** (`$ON_ORIGIN` empty, no merged plan PR, a repo target) — it was deleted, or the
plan predates branches. First ask GitHub whether any sprint ever merged into it:
`. "$SCRIPTS/plan-branch.sh"; plan_branch_recreate_check "$TARGET_REPO" "$PLAN_BRANCH"` — `RECREATE_FROM=main`, or `REFUSE_PR=<n> REFUSE_AT=<sha>` (exit 2: GitHub couldn't be asked — stop, never guess).
**Any hit → refuse to recreate from `main`** — that work lived only on the branch — and name the
newest merge commit as the point to recreate from by hand
(`git push origin <sha>:refs/heads/$PLAN_BRANCH`). No hits → say so and offer
`git -C "$TARGET_PATH" fetch origin main --quiet && git -C "$TARGET_PATH" push origin "origin/main:refs/heads/$PLAN_BRANCH"`;
on a yes, do it before anything else — no sprint of this plan can start without it.

## 7. Closing a sprint's issues

**A sprint's issues close when its PR merges into the plan branch**, not when the plan reaches `main`.
GitHub only honours closing keywords on PRs into the default branch, so a sprint PR into
the plan branch closes nothing by itself. A **workflow** closes them instead —
`.github/workflows/close-on-merge.yml`, in every registered repo — on any merge into a plan branch (`plan/**`, or `<prefix>[0-9]+-**` for a repo's own prefix), from
`/bp:pr` Step 7.6 or the GitHub UI alike, within a minute. No command closes them.

- **What closes:** each `Part of #n` in the PR body that is **this plan's sprint issue** — labelled
  `plan-<id>`, the id read from the base branch — and its open direct sub-issues, minus anything
  labelled `feedback`, which a human closes, always. Any other `Part of` (a code child `/bp:pr` also
  lists, an epic someone wrote by hand) closes nothing by itself. Only the ones still open. GitHub's
  `completed` reason, **no comment** — the PR and the plan are the record.
- **What never runs it:** a PR closed without merging, and any PR into `main` (that route has
  `Closes #N`).
- **A plan branch cut before its repo had it** runs nothing until `main` is merged in — which every
  sprint's start does (`/bp:issue-start`'s refresh).
- **A merge it missed is named, not closed.** The tick (`/bp:build-plan`) checks the sprint issue
  and its code sub-issues after the merge, read-only, and names any still open — the builder closes
  them and looks at the repo's Actions. Nothing but the workflow closes them.

The plan's own PR into `main`, at completion, therefore has nothing left to close: it links the plan
and lists the sprint PRs, and names any sprint issue still open rather than closing it.

## 8. A plan's preview, and running a checkpoint

### The plan's preview

A project opts in with a registry `environments` block, and the
machine with `capabilities.previews: cloudflare` in `cc.config.json`; without both, nothing here happens:
sprints still merge into the plan's branch, and testing is the builder's own — a local port, a tunnel, or
someone pulling the branch. The names are
the contract — every caller derives them from the plan id, and `scripts/plan-env.sh` is the one
thing that creates or deletes:

| When | Who | What |
|---|---|---|
| the plan opens | `/bp:build-plan-create` Step 7.6, before the branch is pushed | `plan-env.sh <project> <id> ensure` — the database, every migration, the seed on a new one; the plan doc's `**Preview:**` line |
| a plan that predates this, or a failed ensure | the runner, at a main run's `init` | `ensure` again; the URL into the run's state and the session's `CC_PREVIEW_URL` |
| every push of the plan branch | the project's deploy workflow | deploys to the plan's own Worker and database — this creates the Worker on the first push |
| the plan completes | `/bp:build-plan-complete` Step 7, behind the archive yes, before anything else is archived | `plan-env.sh <project> <id> destroy` — those two exact names, nothing else |

- **Never a copy of production** — schema plus the project's fixtures.
- **Teardown's guard is the name**, not the token: `destroy` refuses anything in the block's `protect`
  list, the project's own name, or any other shape. The token (`token_env`, in the runner's `.env` with
  its `_NAME`) is D1 Edit and Workers Scripts Edit on that one account; every verb but `name` first
  checks it's active and sees exactly that account.
- **Per plan, not per lane** — a plan's lanes share its preview; each lane's local database is its own.
- **A failure never blocks a plan** — opening it or running a sprint carries on with a warning; only
  completion stops on one, so nothing is archived with its resources still up.

### Running a checkpoint

A checkpoint is a **scenario trial**: an agent plays users through what's built and brings back findings,
options and a recommendation. It arrives **written**: the session that runs it — started by `/bp:build-plan`
(`plan-execute.sh … init --checkpoint <label> --title <name>`), or a person following these steps —
designs the trial, has the design approved, runs it, delivers the doc and stops. It never decides.

**Pass one** is the plan line, written at create or update: **Learn** (the one question), **Trial** (the
rough method), optional **Homework**. A line that still says **I'll see** / **I'll decide** is read as
Trial / Learn. **Pass two** is steps 1–3, at launch.

1. **Read the brief** — the plan line's **Learn**, **Trial** and **Homework**, the plan's Why and Shape,
   and what the steps before it left behind. **The prototype is the plan's preview** (`CC_PREVIEW_URL`,
   or `plan-env.sh <project> <id> name`) at the plan branch's tip. Build nothing and deploy nothing for
   the checkpoint.
2. **Design the trial.** Write `checkpoints/YYYY-MM-DD-<slug>.md` in the plan folder from
   `templates/checkpoint.md` (comments stripped, `status: designing`), with only its **Trial design**
   filled: the question; the scenarios, each a person to play with a script (what they want, what they
   say, what they push back on); what gets counted; what would change the recommendation; the
   **Homework** — the plan line's, plus anything the design needs the builder to do first, each item
   checkable, or `none`; and the caveat — what an agent playing a user can't tell us. If what the trial
   needs isn't built yet, or the project has no preview, the design says so rather than inventing a
   stand-in. Then **link the plan's line**: `read_doc` / `write_doc` the plan to append
   ` — [<name>](checkpoints/<file>)` to the checkpoint's line (an older line's `— not filed yet` is
   replaced), plus `- YYYY-MM-DD — Designed checkpoint <name>.` under Re-plans; keep its other fields.
   The runner's receipt (step 6's file): `title:`, `deciding:`, `url:` (the doc's reader URL — without
   it the runner can't see the design), `status: designing`, `designed: <the time>`. A line that
   already links a doc at `status: designing` is a design an earlier run left: pick it up — the receipt,
   then step 3 — rather than writing a new doc.
3. **The design stop.** Ask the builder to approve the design **and** confirm the homework is done, in
   one question, with the doc's reader URL on its own line at the bottom: *Approved — homework done* →
   the receipt's `status: running`, and on to step 4 in the same turn; *Change something* → edit the
   design in the doc, move the receipt's `designed:`, and end the turn — under the runner the Stop hook
   has it asked again (by hand, ask again); *Not yet — homework pending* → wait at the stop. **No
   scenario is played before the yes.**
4. **Play the trial.** Every scenario, against the preview, through the session's own browser, as the
   design scripted it — the receipt's `played: <n>/<total>` moved after each one, so a long trial reads as
   progress, not as stuck. Screenshots of what each finding rests on, uploaded with the docs service's
   `upload_image` and embedded in the doc — never R2; the doc is the one place to look. Where the
   product keeps a session or record per run, link it.
5. **Write the rest of the doc**, in the template's order: **What happened** — the prototype URL and
   commit, the sessions, a **Numbers** table with one column per scenario and the caveat beside it, each
   finding with the screenshot that shows it and, when it's a fault, **the file and function that cause
   it**, then smaller things seen on the way — then the question in one line, the options each with its
   reversal cost, and a recommended default. Set the doc's `status: open`. **Never the `## Decision`
   section, and never `status: answered`** — they're the builder's, in the doc.
6. **The receipt** (run by the runner only): `tmp/checkpoints/plan-<id>-<label>.md` in the checkout —
   `title:` (the doc's title), `deciding:` (the one-line question), `url:` (the doc's reader URL),
   `status:` (`designing` → `running` → `open`), `designed:` (moves with each revision of the design), `played:` (during the trial). At
   `open` the runner stops supervising; the session says so in its own thread, with the doc's reader URL
   (`unattended-runs.md` §7). By hand, end with the same line in your own session: the checkpoint's
   title, what it's deciding, and its reader URL.

Then it waits. The builder answers in the doc (`## Decision`, `status: answered`), and `/bp:build-plan`
ticks the line, as it ticks every checkpoint.
