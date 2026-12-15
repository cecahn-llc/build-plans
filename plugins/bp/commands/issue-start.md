---
description: Start work on an issue in any registered repo — create a branch, assign the issue to whoever's starting it, load the plan folder when the issue is a sprint of a build plan, then enter plan mode — or, under a plan run, post the plan and stop for approval in the sprint's own thread. Handles sprint issues (an issue with sub-issues) as one branch for the whole batch. Target-aware.
argument-hint: "[project] <issue-number>"
allowed-tools: Bash, Read, Grep, Glob, Write, AskUserQuestion, mcp__docs__list_tree, mcp__docs__search, mcp__docs__read_doc, mcp__docs__write_doc
---

## Step 0 — Resolve the target repo (every orchestration skill starts here)

The first whitespace-delimited token of `$ARGUMENTS` *may* be a registered project name. Decide the target:

```bash
SCRIPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/scripts"; eval "$("$SCRIPTS/config.sh")"
FIRST="$(printf '%s' "$ARGUMENTS" | awk '{print $1}')"
if "$SCRIPTS/target.sh" --list | grep -qxF "$FIRST"; then
  eval "$("$SCRIPTS/target.sh" "$FIRST")"   # explicit target; rest of $ARGUMENTS is the issue number
  NUM="$(printf '%s' "$ARGUMENTS" | cut -s -d' ' -f2-)"
else
  eval "$("$SCRIPTS/target.sh")" || { "$SCRIPTS/target.sh" --list; exit 2; }  # resolve from cwd
  NUM="$ARGUMENTS"
fi
```

If the resolver exits non-zero (you're in the hub with no project named and cwd isn't a registered repo), show the project list and ask which one. After this step you have `$TARGET_NAME $TARGET_PATH $TARGET_REPO $TARGET_PROFILE` and `$NUM`.

All git/gh below targets the resolved repo: `gh ... -R "$TARGET_REPO"`, `git -C "$TARGET_PATH" ...`.

## Step 1 — Resolve the issue number, load it, and detect a sprint

Use `$NUM`. If empty, check whether an issue was just created in this thread; if still unclear, ask which issue to start. Then fetch it, and check where it sits in the sub-issue hierarchy:

```bash
gh issue view "$NUM" -R "$TARGET_REPO"
# Keep these NEWLINE-separated — never `tr '\n' ' '`. zsh (the Bash tool's shell) does not
# word-split unquoted vars, so a space-joined "22 23 " iterates as ONE item and the sub-issue
# assignment loop silently targets a bogus issue "22 23 ". Loop them with `while read` instead.
# The sub_issues payload carries full issue objects (state + labels), so one call answers everything.
# An issue's children are its work items, all on this one branch. Two KINDS, and the split matters:
# code children produce a diff and are closed by the PR; feedback children (label `feedback`) produce
# an artifact + a decision, are worked FIRST, and are closed by a human — never by the PR.
SUBJSON="$(gh api "/repos/$TARGET_REPO/issues/$NUM/sub_issues" 2>/dev/null || echo '[]')"
FB='([.labels[]?.name] | index("feedback"))'   # truthy for a feedback sub-issue
# Batch children, NEWLINE-separated — never comma- or space-joined. zsh (the Bash tool's shell) does
# not word-split unquoted vars, so a joined "22 23" iterates as ONE item and the sub-issue assignment
# loop silently targets a bogus issue "22 23". Loop it with `while read`.
SUBS="$(printf '%s' "$SUBJSON"    | jq -r ".[] | select($FB | not) | .number")"
# Feedback children, comma-joined — these are only ever displayed, never looped.
FB_OPEN="$(printf '%s' "$SUBJSON" | jq -r "[.[] | select($FB and .state == \"open\")   | .number] | map(tostring) | join(\",\")")"
FB_DONE="$(printf '%s' "$SUBJSON" | jq -r "[.[] | select($FB and .state == \"closed\") | .number] | map(tostring) | join(\",\")")"
# The REST issue payload has NO `.parent` object — the parent is only exposed as `parent_issue_url`
# (empty/absent when the issue isn't a sub-issue), so derive the number from its last path segment.
PARENT_OF="$(gh api "/repos/$TARGET_REPO/issues/$NUM" --jq '.parent_issue_url // "" | split("/") | last' 2>/dev/null)"
IS_FB="$(gh issue view "$NUM" -R "$TARGET_REPO" --json labels --jq '[.labels[].name] | index("feedback") // empty' 2>/dev/null)"
echo "subs=[$(printf '%s' "$SUBS" | tr '\n' ',')] feedback_open=[$FB_OPEN] feedback_closed=[$FB_DONE] parent='$PARENT_OF' is_feedback='$IS_FB'"
```

**One branch, one plan, all the children.** Whatever it has, `$NUM` and every child run together — feedback children first (they're what the code depends on), then the code. That's the same shape a sprint has always had; a feedback child is just a work item whose output is an artifact and a decision rather than a diff.

The **mode** only decides *where the acceptance criteria live* — which changes how you read the parent, not how you execute:

- **`$SUBS` is non-empty → sprint mode.** `$NUM` is a sprint parent (written by `/bp:sprint-plan`): **its body is the plan, and the ACs live in the children.** Load every code child now — `gh issue view <n> -R "$TARGET_REPO"` for each — so you have their full acceptance criteria for Step 6.
- **`$SUBS` is empty → normal mode.** `$NUM` carries its own problem statement and its own ACs, and any children are feedback items serving *it*.
- **`$PARENT_OF` is non-empty and `$IS_FB` is empty → this issue belongs to sprint `#$PARENT_OF`.** Say so and offer to start the parent instead (`/bp:issue-start $TARGET_NAME $PARENT_OF`) — starting one child alone puts it on its own branch and breaks the single-PR model. **Warn, don't refuse.**
- **`$IS_FB` is non-empty → you've named a feedback child directly.** It's a work item of `#$PARENT_OF`, not standalone work: offer to start the parent so the artifact and the code it unblocks share one branch and one plan. **Warn, don't refuse.**

`$FB_OPEN` / `$FB_DONE` apply in **both** modes — an issue can have feedback children whether or not it's a sprint, and a sprint's member issues can have their own. Step 1.5 picks them up either way.

Where the steps below differ by mode, the difference is called out; everything else is identical.

## Step 1.5 — What needs feedback before any code?

Per `${CLAUDE_PLUGIN_ROOT}/processes/feedback-before-code.md`, **a PR is too late for feedback** — so the decisions worth the team's eyes (Design, Architecture, Schema, Prompt) get settled now, while changing them is still cheap.

**These are work items, and working them is part of this command's job.** A feedback child isn't a box to tick before the real work starts — producing its artifact *is* real work, and often the hardest thinking in the issue: drawing the two design variants, writing the schema out with its migration story, diagramming where a new service sits and what it costs, pulling a real sample of what a prompt currently returns. Plan to **do that work here, on this branch, with the user**, the same way you'd plan a code step. Then the code follows from what it settled.

Read the body's **Feedback needed** section (if any) and the `$FB_OPEN` / `$FB_DONE` children from Step 1, then judge it against the *real* scope — which is usually sharper now than it was at create time:

- **`$FB_OPEN` is non-empty** → load each one. What it's waiting on becomes a Phase 0 work item in Step 6, with actual substeps for producing the artifact — not a one-liner saying "get feedback". Getting it **closed** is that item's finish line.
- **`$FB_DONE` is non-empty and `$FB_OPEN` is empty** → **the conversation happened; the subject is finished.** Read the closed issues so their decisions inform the plan, say in one line that feedback is settled, and move on. Don't reopen them, don't ask for more feedback, and don't propose new areas unless the scope genuinely changed since — re-litigating a settled decision is the same interruption in a different costume.
- **The body declares an area with no sub-issue open** → that's a Phase 0 step too: open it when you get there (Step 6.5).
- **No section, but the scope obviously needs feedback on something** — it clearly changes the schema, adds a service, alters a visual surface with no picture settled, or changes a prompt → say so in one sentence, **ask how they plan to get feedback on it**, and offer to add it. Don't silently invent ceremony, and don't silently skip a real decision.
- **Nothing needs feedback** → normal, carry on.

If an area names an artifact that already exists (an **accepted** ADR, a `.pen` file, a prompt doc), load it before planning — its decision is an input, not something to re-litigate. A `proposed` ADR is the opposite: it *is* the thing feedback is being sought on, so treat it as the Phase 0 artifact, not as a decision.

**Never propose a reviewer and never name a person.** Ask *how* feedback happens; the *who* is the author's, always.

## Step 2 — Decide the plane: in a work tree vs. the hub

This is the **Start** stage of `${CLAUDE_PLUGIN_ROOT}/processes/issue-pipeline.md`. The default is **branch in place** in the target's main working tree — a worktree is a filesystem/parallelism tool, reached for only when two branches must be live at once. Plan mode and the build happen inside a git work tree of the target (the main repo or one of its worktrees — a worktree is *not* under the main-repo path, so detect via git, not a path prefix):

```bash
TOP="$(git rev-parse --show-toplevel 2>/dev/null || true)"
IN_REPO=0
if [ -n "$TOP" ]; then
  if [ "$TOP" = "$TARGET_PATH" ]; then IN_REPO=1; WORKDIR="$TOP"
  elif [ -n "$TARGET_WORKTREE_PARENT" ] && [ "${TOP#"$TARGET_WORKTREE_PARENT"/}" != "$TOP" ]; then IN_REPO=1; WORKDIR="$TOP"
  fi
fi
```

- **`IN_REPO=1`** (cwd is the target's main repo or one of its worktrees) → branch in place here: full flow on `$WORKDIR`: branch (Step 3), take the issue (Step 4), doc context (Step 5 — the plan folder), then plan mode (Step 6).
- **`IN_REPO=0`** (you're in the hub targeting a *different* repo) → don't plan here; it would build context in the wrong place. **Branch in place there**, not in a new worktree — open the target's main working tree and run `/bp:issue-start` in it:

  > `code "$TARGET_PATH"` → then `/bp:issue-start $TARGET_NAME $NUM` in the new window.

  Then **STOP** (the branch and assignment happen once you're in that work tree).

  **Use a worktree only for parallel work** — when this issue's branch must be live *alongside* other work (a long build/dev-server on another branch, or comparing branches). Then offer `/bp:worktree-start $TARGET_NAME $NUM` instead.

## Step 3 — Get on the issue's branch (only when IN_REPO=1)

Read the current branch state, and which route this issue takes. The stage helper tells you whether work on the *current* branch is committed/reviewed/PR'd, so you can move on without stranding it — and, evaluated for `#$NUM`, whether the issue is filed into a build plan:

```bash
CUR="$(git -C "$WORKDIR" branch --show-current)"
git -C "$WORKDIR" status --short
eval "$("$SCRIPTS/stage.sh" "$TARGET_NAME" --plan none)" 2>/dev/null || true   # evaluates $CUR: STAGE_PR_STATE, STAGE_GATE, STAGE_COMMITS — its route is not read here (one query per fact)
CUR_PR_STATE="${STAGE_PR_STATE:-none}"
git -C "$WORKDIR" fetch origin --quiet      # stage.sh never fetches; a plan branch pushed elsewhere is invisible until this
unset STAGE_ROUTE_OK STAGE_ROUTE_STOP
eval "$("$SCRIPTS/stage.sh" "$TARGET_NAME" --issue "$NUM")" 2>/dev/null || true   # evaluates #$NUM: STAGE_PLAN_ID, STAGE_PLAN_BRANCH
# The route stop: unknown, missing, or stage.sh died — one message, stage.sh's own. Unset = it never ran = unknown.
[ "${STAGE_ROUTE_OK:-0}" = 1 ] || { echo "${STAGE_ROUTE_STOP:-stage.sh did not run — the route is unknown, not main.}"; exit 2; }
PLAN_ID="${STAGE_PLAN_ID:-}"; PLAN_BRANCH="${STAGE_PLAN_BRANCH:-}"; PLAN_FOLDER="${STAGE_PLAN_FOLDER:-}"
echo "cur=$CUR cur_pr=$CUR_PR_STATE plan_id='$PLAN_ID' plan_branch='$PLAN_BRANCH'"
```

**Two routes, decided by the issue's label — never by git.** `$PLAN_ID` comes from a `plan-<id>` label that the build-plan commands applied when the sprint was filed. Without it the issue is on the **main route** — branch off `main`, PR to `main` — exactly as before, even while a plan is live alongside; nothing moves onto the plan route after the fact. With it, the issue is a sprint of that plan and takes the **plan route**: it branches off the plan branch (`<prefix><id>-<slug>`, `plan/` by default), which has just had `main` merged into it, and its PR will target that branch (`/bp:pr` reads the same label).

- **`$PLAN_ID` set, `$PLAN_BRANCH` empty** → the route stop above already caught it: `stage.sh` reports a missing plan branch as `STAGE_ROUTE_OK=0` with the same one message `/bp:review`, `/bp:pr` and `/bp:latest` print. Never guess the slug and never create a plan branch here.

**The plan-route refresh** — run it wherever the bullets below say so. The plan branch is remote-only by design: it's touched on a detached checkout and pushed, never kept as a local plan branch that goes stale. `main` reaches a sprint only through it, so every sprint starts current and the sprint's PR diff against the plan branch stays the sprint's own work:

```bash
[ -z "$(git -C "$WORKDIR" status --porcelain)" ] \
  || { echo "uncommitted changes — /bp:commit (or stash) first; the refresh moves HEAD"; exit 2; }   # same guard as /bp:latest
BEFORE="$(git -C "$WORKDIR" rev-parse HEAD)"                       # for the DB check below; origin was fetched at the top of Step 3
git -C "$WORKDIR" rev-parse --verify --quiet "refs/remotes/origin/$PLAN_BRANCH" >/dev/null \
  || { echo "plan branch $PLAN_BRANCH is not on origin — /bp:build-plan $TARGET_NAME $PLAN_ID recreates it if the plan is active; else drop the label"; exit 2; }
git -C "$WORKDIR" checkout --detach "origin/$PLAN_BRANCH"
git -C "$WORKDIR" merge origin/main
"$SCRIPTS/plan-lock.sh" "$WORKDIR" "$PLAN_ID" -- git -C "$WORKDIR" push origin "HEAD:refs/heads/$PLAN_BRANCH"   # under the plan's merge lock (a lane may be merging); rejected → fetch, merge "origin/$PLAN_BRANCH", push again; exit 75 → wait a minute, retry
git -C "$WORKDIR" checkout -b "{number}-{kebab-slug}"
```

- **The merge conflicts** → the same protocol as `/bp:pr` Step 2: resolve each conflict understanding *both* sides, verify with the repo's own build/test, show the resolution, **ask before committing**. **Genuinely ambiguous** → `git -C "$WORKDIR" merge --abort`, then `git -C "$WORKDIR" checkout "$CUR"` so nobody is left on a detached HEAD, list the files, and stop — **no sprint branch gets created** off a plan branch that isn't current.
- **The tree is dirty** → the guard on the first line stops before anything moves; nothing is checked out, nothing is pushed. `/bp:commit` first.
- **The push is rejected** (someone pushed to the plan branch meanwhile) → `fetch`, `merge "origin/$PLAN_BRANCH"`, push again. Nothing is ever force-pushed.

Decide based on `$CUR`:

- **Already on this issue's branch** (`$CUR` starts with `$NUM-`) → you're set; skip creation and go to Step 4. **In a lane** (`CC_LANE=1` — the plan runner cut this worktree for one of two parallel sprints; a plan's main run in its own worktree, because another plan holds the checkout, is *not* a lane and refreshes as below): **skip the refresh** — the runner refreshed the plan branch just before the lane forked, and a lane never pushes the plan branch itself; at most `git -C "$WORKDIR" merge "origin/$PLAN_BRANCH"` (conflicts → the protocol above). **Plan route, otherwise:** with a clean tree, still run the refresh (through the push — skip its final `checkout -b`), then come back and bring the plan branch in: `git -C "$WORKDIR" checkout "$CUR" && git -C "$WORKDIR" merge "origin/$PLAN_BRANCH"` (conflicts → the protocol above). A dirty tree skips the refresh: say so in one line and point at `/bp:commit` then `/bp:latest`, which does the same merge.
- **On `main`** → create the branch `{number}-{kebab-slug}` (slug from the issue title):
  - *Main route:*
    ```bash
    git -C "$WORKDIR" checkout main && git -C "$WORKDIR" pull --ff-only && git -C "$WORKDIR" checkout -b "{number}-{kebab-slug}"
    ```
  - *Plan route:* the refresh block above — it ends on the new branch.
- **On a *different* feature branch** → branch in place, but don't strand or disrupt that branch:
  - **Its PR is merged** (`$CUR_PR_STATE=merged`, working tree clean) → you're moving on. Main route: `git -C "$WORKDIR" checkout main && git -C "$WORKDIR" pull --ff-only`, then create the new branch; plan route: the refresh block. Recommend a **`/clear`** first — new issue, new session; the branch + plan doc carry the state (see `${CLAUDE_PLUGIN_ROOT}/processes/issue-pipeline.md`).
  - **Uncommitted work, or no/open PR** (`git status` dirty, or `$CUR_PR_STATE` is `none`/`open`) → don't silently switch. Offer to `/bp:commit` (and `/bp:pr` if it's ready) first, then create the new branch as above (+ `/clear`); **or**, if you need both branches live at once, open a worktree (`/bp:worktree-start $TARGET_NAME $NUM` — it starts a labelled issue off its plan branch too). Ask which.

Examples: #548 "Create a more robust skills structure" → `548-robust-skills-structure`; #123 "Fix login redirect bug" → `123-fix-login-redirect-bug`.

**Whenever that `pull --ff-only` ran — or the plan-route refresh moved HEAD — catch the dev database up before planning.** You just pulled main onto this machine (directly, or through the plan branch); git moved no migrations into the database, so the branch starts against a stale schema. Capture `BEFORE="$(git -C "$WORKDIR" rev-parse HEAD)"` *before* the pull (the refresh block already does), then after branching:

```bash
"$SCRIPTS/migrations.sh" check "$WORKDIR" "$BEFORE"    # reports only
```

Report it, **ask** before applying, and `"$SCRIPTS/migrations.sh" record "$WORKDIR"` only after a successful apply. `UNAPPLIED` is usually longer than `ARRIVED` — that older backlog is the drift worth naming out loud. Exit `0`/no output means the repo has no database; say nothing. Full contract: `${CLAUDE_PLUGIN_ROOT}/processes/db-sync.md`. This never blocks starting the issue: if it's declined or the DB is unreachable, note it and carry on to the plan.

**Sprint mode uses the same convention**, keyed on the *parent*: #712 "Sprint: auth hardening" → `712-auth-hardening`. One branch carries the whole batch — never a branch per sub-issue. (Keeping the `{number}-{slug}` shape is load-bearing: `scripts/stage.sh` finds a branch by `refs/heads/${ISSUE}-*`.)

## Step 4 — Take the issue

Work is now starting — put your name on the issue so it shows who's on it:

```bash
gh issue edit "$NUM" -R "$TARGET_REPO" --add-assignee @me
```

`@me` is the authenticated `gh` user — the person running the command, which is who's doing the work. Use `--add-assignee` (never `--remove-assignee`): if someone else is already on it, starting work makes you a *second* assignee rather than silently pushing them off. If the user says they're starting it on someone else's behalf, pass that login instead of `@me`. Assignment isn't fatal — if the call fails (no write access, unknown login), say so in one line and carry on; the branch still stands.

**With children (sprint batch and/or open feedback items):** assign the parent and every child that's now underway — including the feedback ones, because producing their artifacts is work starting right now:

```bash
{ printf '%s\n' "$NUM"; printf '%s\n' "$SUBS"; printf '%s\n' "$FB_OPEN" | tr ',' '\n'; } | while read -r n; do
  [ -n "$n" ] || continue
  gh issue edit "$n" -R "$TARGET_REPO" --add-assignee @me
done
```

(Quoted `while read`, not `for n in $SUBS` — see the Step 1 note on zsh word-splitting. `$FB_OPEN` is comma-joined, so `tr` splits it — **not** `${FB_OPEN//,/$'\n'}`, which zsh expands to a literal `$'\n'` and would assign a bogus issue `41$'\n'44`. Keep the `printf '%s\n'`: without the trailing newline `read` silently drops the last number. `$FB_DONE` is deliberately excluded — those are already settled.)

**Assigning yourself is not tagging anyone.** `@me` is the person running the command. Never add anyone else to a feedback child — the rule against naming reviewers holds here exactly as everywhere else.

## Step 5 — Load the plan folder

When `$PLAN_ID` is set (Step 3) and the target has a docs home (`$TARGET_DOCS_HOME` non-empty), load the plan folder before anything else. A sprint of a plan is written against it:

- `build-plans/<id>-<slug>/index.md` — the plan: its goal, the sprint this issue is, the Holds, and what the previous sprint left behind. `<id>-<slug>` is the plan branch less its prefix (`$PLAN_FOLDER`); if that path isn't there, `list_tree` `$TARGET_DOCS_PATH/build-plans` and take the folder whose name starts with `<id>-`.
- `build-plans/<id>-<slug>/ledger.md` — the plan-local rules `/bp:review` applies on top of the product's quality policy, and every finding earlier sprints' reviews left unfixed. A deferral or follow-up this sprint is meant to pick up is a plan input.
- `build-plans/<id>-<slug>/decisions/*.md` — the plan's own ADRs. They bind the plan's sprints while the plan runs and are promoted to the product's `decisions/` (or dropped) when `/bp:build-plan-complete <id>` completes the plan, so read all of them, `proposed` included.

`read_doc` each on `$TARGET_DOCS_SERVER` at `$TARGET_DOCS_PATH/<path>` (`mcp`), or the same files under `$TARGET_DOCS_HOME` (`fs`). Server unreachable → say so and stop rather than planning blind. **One redirect on the plan route:** a new ADR surfaced while planning is written to the **plan's** `decisions/YYYY-MM-DD-<slug>.md`, not the product's, and gets no line in the product's `decisions/index.md`; completion (`/bp:build-plan-complete`, once every sprint is ticked) is what promotes it. Step 6's Phase 0 ADR follows this.

## Step 6 — Enter plan mode and propose a plan (in-repo only)

Only when `IN_REPO=1`. Once on the branch with doc context loaded, enter plan mode and propose a plan grounded in what follows.

**Under the runner** (`CC_UNATTENDED=1`) **the approval is the sprint's plan-approval stop (Stop A), not plan mode** — the same rule the runner's standing instructions give (`${CLAUDE_PLUGIN_ROOT}/processes/unattended-runs.md`). Don't enter plan mode. Write the plan exactly as below, persist and post it (Step 7), then write `tmp/runs/$NUM.plan-note` — the plan's URL (the comment's, or in sprint mode the sprint issue's) and its **In plain terms** section, under forty lines — and **end your turn**. The session's Stop hook then has it ask the builder, in the sprint's own thread: an AskUserQuestion carrying the In plain terms, with **Approve it** / **Change something** / **Not yet**, and the plan's URL on its own line at the bottom. Approved → `mkdir -p tmp/runs && date -u > tmp/runs/$NUM.approved` and carry on to the build in the same turn; changes asked → change the plan, post it again (a new comment opening with what changed — or in sprint mode, the body's plan section rewritten in place), rewrite the note, and end your turn again. Run by hand, none of this applies: plan mode, as always.

The plan is grounded in:

- The issue title, body, and acceptance criteria
- The Feedback needed areas, any open feedback sub-issues (`$FB_OPEN`), and the decisions recorded in closed ones (`$FB_DONE`), if Step 1.5 found any
- (plan route) the plan folder from Step 5 — honour its `decisions/`, align to its sprint brief and Holds, and treat the ledger's deferrals as inputs
- Related code found in `$TARGET_PATH`
- Any constraints or notes from the issue

**Fill `${CLAUDE_PLUGIN_ROOT}/templates/plan.md`.** Its section order is the point, not a formality:

1. **In plain terms** — 3–5 sentences for someone who has never seen the codebase
2. **How this closes the issue** — a table mapping every acceptance criterion, quoted verbatim, to the thing that satisfies it
3. **What you'll see change** — before/after, from the outside
4. **Risks & what we're not doing**
5. `<details>` **Technical detail** — approach, file-level steps, tests, docs

**Sections 1–4 are what a human approves; section 5 is for you.** Write them in that order and don't let technical detail leak upward — no file paths or function names above the fold unless the library *is* the decision. A plan that opens with a list of files gets rubber-stamped, because the person reading it has no way in. If you can't write section 1, you don't understand the issue well enough to plan it yet — go back and ask.

**Every acceptance criterion needs a row in the section-2 table.** If one has no row, say so explicitly and stop: either the plan is incomplete, or that criterion belongs in a follow-up issue. Silently dropping one is how a PR arrives "technically done" with the user's problem still there.

**Phase 0 — feedback, before any code** (only when Step 1.5 found something needing it). Per `${CLAUDE_PLUGIN_ROOT}/processes/feedback-before-code.md`, this goes ahead of *every* code step, because once a diff exists the decision has already been made:

1. **For each area, plan what reviewers actually need to see** — the two design variants and a Loom, the diagram plus what it costs and what it replaces, the before/after schema and its migration story, the current prompt with a real sample of its current output. That content goes **in the feedback sub-issue's body**, not behind a link: someone opening it cold has to be able to respond without hunting.
2. **Name the specific questions being asked.** Two or three where an outside opinion actually changes the outcome — "thoughts?" gets you "looks good". If you can't name one, say so: that's a sign the sub-issue isn't needed and the artifact can just be attached to the issue.
3. **Ask how the user plans to get feedback**, and take the answer as given. **Never propose or name a reviewer, a role, or a channel** — no `@`-mentions, no assignees, no "post it in #eng". You don't know the team's roster; if asked, say so and leave it to them.
4. **Write it into the plan as Phase 0** (`${CLAUDE_PLUGIN_ROOT}/templates/plan.md` has the slot) — **as real work with real substeps**, at the same grain as a code phase. "Draft two layouts for the run-history screen and export frames" is a step; "get design feedback" is not. This is the work you and the user do together on this branch before the code starts.
5. **Name the park point.** Every feedback item has a step in the middle that runs at human speed: once it's shared, the answers come back whenever they come back. The plan has to say so plainly rather than pretending it flows straight through — Phase 0 runs to *shared*, then it waits. Say what happens meanwhile: usually the code steps wait too (that's the point), but if some are genuinely independent of the decision, name which and offer to start there. **This is the one thing a sprint batch doesn't have, and the plan is dishonest if it hides it.**
6. Phase 0 ends in two explicitly human steps: **you share it**, and **you close it** once the feedback is in and the decision is made. The plan says so; it never does either. Closing is the finish line — the item isn't done when the sub-issue is filled, it's done when it's closed with a note saying what was decided.

**Post no comment and notify nobody.** Not on the issue, not on the sub-issue, not anywhere — no status note, no ping, however politely worded. The sub-issue's own **Status** line is the record of whether there's anything to look at yet, and the author decides when it goes out. This replaced a "vetting status" comment that named a guessed reviewer at plan time and pointed them at an artifact that didn't exist; don't reinvent it.

Nothing here is a hard stop. Where the deeper write-up lives is unchanged — an ADR at `$TARGET_DOCS_PATH/decisions/YYYY-MM-DD-<slug>.md` (`status: proposed`, from `${CLAUDE_PLUGIN_ROOT}/templates/adr.md`) and a prompt doc as a research round at `$TARGET_DOCS_PATH/research/prompts/YYYY-MM-DD-<slug>.md` (from `${CLAUDE_PLUGIN_ROOT}/templates/prompt-doc.md`, frozen once written, listed in `research/index.md`), both written with `write_doc` on `$TARGET_DOCS_SERVER` (`mcp`), or as files under `$TARGET_DOCS_HOME` (`fs`); a `.pen` file in the repo's `design/`. Those are the *depth*; the sub-issue body is the *ask*. Section 2's mapping table still covers every acceptance criterion.

**Sprint mode — plan once across the whole batch, not once per issue.** The sprint issue's body is the brief:

1. Read the parent body end to end: **Scope**, the **Issue List (priority order)** with sizes + dependencies, the **Cross-Issue Analysis** (redundancies / synergies / conflicts / single-branch risks), the resolved **Questions & Decisions**, the **Execution Notes**, and the **Deferred** list — *don't pull deferred issues in*.
2. Combine it with the sub-issue bodies you loaded in Step 1 for the full acceptance criteria.
3. Produce **one** plan covering the entire batch: the order to work the issues (the parent's stated order, not the numeric order), what each touches, the **shared-file coordination** the parent calls out (e.g. a single version bump, one README/doc reconciliation at the end rather than per-issue), and the tail — a single `/bp:review` and a single `/bp:pr` closing every **code** sub-issue plus the parent. Any **feedback** child (of the parent or of a member issue) is Phase 0 of this same plan, ahead of the code it unblocks — and is **not** in that closing list.
4. No per-issue branches and no per-issue plan gates. If a **true blocker** surfaces mid-execution — a decision you can't make without the user, or an external dependency — **post it as a comment on the sprint issue** (`gh issue comment "$NUM" -R "$TARGET_REPO"`) rather than making a silent design call.

## Step 6.5 — Open any feedback sub-issue the plan calls for

Once the plan is approved, open a sub-issue for each area Step 1.5 flagged that doesn't have one yet, filling `${CLAUDE_PLUGIN_ROOT}/templates/feedback-issue.md`. Opening it now — before the artifact is finished — is deliberate: it lets the team see the decision coming while it's still cheap to influence. That only works if its **Status** section says plainly that it isn't ready yet and what it's waiting on.

```bash
gh label create feedback -R "$TARGET_REPO" --color 0e8a16 --description "Feedback sub-issue — a decision needing the team's eyes before code" 2>/dev/null || true
FB="$(mktemp -t feedback-body)"        # write the filled template here, then:
FURL="$(gh issue create -R "$TARGET_REPO" --title "<Area> feedback: <what's being decided>" --body-file "$FB" --label feedback)"
FNUM="${FURL##*/}"
CID="$(gh api "/repos/$TARGET_REPO/issues/$FNUM" --jq .id)"
gh api -X POST "/repos/$TARGET_REPO/issues/$NUM/sub_issues" -F sub_issue_id="$CID" --jq '.number' \
  && echo "  #$FNUM attached to #$NUM" || echo "  ⚠️ opened #$FNUM but could not attach it to #$NUM"
```

The `feedback` label is what keeps Step 1's sprint detection from mistaking these for a batch — don't drop it. **No assignee, no `@`-mention, no comment.** Hand back the URL; sharing it is the user's call.

In sprint mode a feedback sub-issue still attaches to **its own issue**, never the sprint parent (`${CLAUDE_PLUGIN_ROOT}/processes/feedback-before-code.md`).

**Then say where the work starts, once and clearly.** Whenever this issue has open feedback children — just opened or already there — close out the command by naming them as the first work on this branch, and offer to start:

> Phase 0 on this branch is #\<n> \<title>: \<the artifact to produce>. Once it's in the issue you share it, and it parks there until the answers come back — the code steps are sequenced behind that. Want to start on \<the artifact> now?

Ask it as a real question and take the answer. **It is not a gate** — if they'd rather start on the code, that's their call and you carry on without arguing; just say which steps the pending decision could invalidate. What you don't do is chase it silently or repeatedly: say it once here, and let `/bp:commit` and `/bp:pr` surface it later from `$STAGE_FEEDBACK_OPEN`.

**If every feedback sub-issue is already closed (`$FB_OPEN` empty), say nothing at all.** No "consider getting feedback", no offer to open more. The subject is finished.

## Step 7 — Persist the plan: `tmp/plans/` + one issue **comment** (a sprint: its body)

Plans are pipeline artifacts, not documentation. They land in **two** places — never the docs service (never `write_doc` a plan), and never a single issue's *body*. **One exception — sprint mode:** a sprint issue's body already *is* the batch's plan, so the implementation plan goes **into that body**, under the batch, and there is no plan comment. Its sub-issues keep their bodies as problem statements.

**Why a comment, not the body.** The body is what the whole team reads to understand the *problem*; burying a technical plan in it is what made issues unreadable and un-arguable. A comment is just as durable on GitHub (it survives a `/clear`, and it's what rehydrates the work later), it's chronological — so a re-plan *appends* instead of needing a section surgically replaced — and it leaves the body as the problem statement it's supposed to be.

**a) The working copy — repo-local and gitignored.** Before writing, make sure `tmp/` is ignored, so plan and review docs can never be committed:

```bash
mkdir -p "$WORKDIR/tmp/plans"
# Probe a concrete file path, not the bare dir: `git check-ignore tmp` reports "not ignored"
# even when a `tmp` / `tmp/` pattern is present, which would append a duplicate rule.
if ! git -C "$WORKDIR" check-ignore -q tmp/plans/.keep; then
  # Add a leading newline when .gitignore doesn't end in one — appending blind to a file whose
  # last line has no trailing \n fuses the two rules ("node_modules" + "tmp/" -> "node_modulestmp/"),
  # silently breaking the existing rule AND failing to ignore tmp/.
  GI="$WORKDIR/.gitignore"
  [ -s "$GI" ] && [ -n "$(tail -c1 "$GI")" ] && printf '\n' >> "$GI"
  printf 'tmp/\n' >> "$GI"; echo "added tmp/ to .gitignore"
fi
```

Write the plan with the Write tool to `"$WORKDIR/tmp/plans/${NUM}-<kebab-slug>.md"` — same slug as the branch, the **full** template including the technical detail. **No frontmatter**; start at the title. (`stage.sh` looks for `tmp/plans/<issue>-*.md` as the Start-stage signal. Don't rely on the harness's `plansDirectory` setting to put it there — a worktree doesn't inherit it; write the file explicitly.)

**b) The durable copy — one comment on the issue, or a sprint issue's body.** Once the plan is approved, post it (under the runner: post it before the approval — it is what the plan-approval stop shows):

```bash
# Sprint mode is re-read here: each Bash call is a fresh shell, so Step 1's $SUBS is long gone.
NCODE="$(gh api "/repos/$TARGET_REPO/issues/$NUM/sub_issues" --jq '[.[] | select(([.labels[]?.name] | index("feedback")) | not)] | length' 2>/dev/null || echo 0)"
if [ "${NCODE:-0}" -gt 0 ]; then   # sprint mode: into the sprint issue's body, under the batch — replaced in place on a re-plan
  "$SCRIPTS/sprint-plan-body.sh" write "$TARGET_REPO" "$NUM" "$WORKDIR/tmp/plans/${NUM}-<kebab-slug>.md"
else
  gh issue comment "$NUM" -R "$TARGET_REPO" --body-file "$WORKDIR/tmp/plans/${NUM}-<kebab-slug>.md"
fi
```

The file is already in the right shape — sections 1–4 plain and visible, the technical detail inside the `<details>` block — so the comment renders readable by default and the full plan is one click away. Post it **verbatim from the file**; don't regenerate a second version for the comment, which is exactly the duplication this replaces.

If you **re-plan** later, post a *new* comment rather than editing the old one, and open it with one line saying what changed and why. The history of how the plan moved is worth more than a tidy single comment, and it costs nothing. **In sprint mode** the same command rewrites the body's plan section in place — open the plan with that one line instead; GitHub's edit history keeps the earlier versions.

In sprint mode this goes on the **parent** issue's body — one plan covers the batch, and no plan comment is posted.

**Outside sprint mode, never write the plan into the issue body.** Not as `## Implementation plan`, not as an appendix. If a previous run left one there, leave it alone unless the user asks you to clean it up — migrating old issues isn't this command's job.
