---
description: Plan a sprint across a batch of issues in any registered repo — flesh out each issue, find cross-issue redundancies/synergies/conflicts, order them, flag the risks of shipping them on one branch, then open a sprint issue that owns the batch as sub-issues. Target-aware.
argument-hint: "[project] <#> <#> … | [project] --label <name> | --milestone <name> | [project] --planning <plan-id> <sprint label>"
allowed-tools: Bash, Read, Grep, Glob, Write, AskUserQuestion, mcp__docs__list_tree, mcp__docs__search, mcp__docs__read_doc
---

Sprint planning front-loads every decision for a *batch* of issues so they can be worked through — on a single long-running branch — with minimal interruption. The methodology is `${CLAUDE_PLUGIN_ROOT}/processes/sprint-planning.md`; this command is the target-aware wrapper that collects the batch, runs the pass, and **opens a sprint issue** whose body *is* the plan, with every in-scope issue attached to it as a **sub-issue**. **Read `${CLAUDE_PLUGIN_ROOT}/processes/sprint-planning.md` once at the start** — it is the enrichment/sizing/ordering rubric; don't restate it, apply it.

The sprint plan lives **only** in that issue — no sprint doc anywhere, in a vault or the docs service, and no separate lifecycle field. `/bp:issue-start <sprint-issue#>` picks it up from there and works the whole batch on one branch. This command writes no docs. The record *across* sprints is the feature's **build plan** in `build-plans/`, and only the build-plan commands write it — the hand-off points there.

## Planning mode — a planning run files the sprint

`--planning <plan-id> <sprint label>` (e.g. `--planning 2 5`) is how a build plan's **planning run** files an unfiled sprint unattended (`${CLAUDE_PLUGIN_ROOT}/processes/unattended-runs.md`). Run by hand without it, nothing below changes: every gate asks, as it always has. With it, set `PLANNING=1`, `$PLAN_ID` and `$SPRINT_LABEL`, and the steps run with these differences — **the same rubric, no stops**:

| Step | By hand | In planning mode |
|---|---|---|
| 1 — the batch | from `$SCOPE`, confirmed | from the plan's Sprint `<label>` line: its **Candidates** (each an existing issue, or one filed now from `${CLAUDE_PLUGIN_ROOT}/templates/issue.md` with `gh issue create`, no further ceremony), **First** first, **Done when** as the goal. Not confirmed. `## Before the next sprint` not `- none` → don't file anything: ask (below) |
| 2 — feedback before code | asks how they'll get feedback | an issue that needs it gets its **Feedback needed** section and the decision is named in the sprint issue's Questions & Decisions as *needs feedback before code*; a decision that can't wait for the plan approval → ask (below) |
| 4 — the single-branch risk gate | an explicit decision | the Recommended call — one branch, unless a risk names an issue that should ship alone, then defer it — **written into the sprint issue's Cross-Issue Analysis with the reason**, and named in the run's plan-note so the builder sees it at the approval stop. Never skipped, never silent |
| 5 — open questions | answered with the user | each answered with its Recommended option and written under Questions & Decisions as *A: … (recommended, taken)*; one with **no** recommended answer → ask (below) |
| 6 — bodies | shown, then a yes | written straight back; the approval stop covers them |
| 7 — the sprint issue | name asked if unclear, then "yes, create it" | named from the plan's line (`Sprint <label>: <name>`), created without asking |
| 8 — hand-off | points at the build plan and `/bp:issue-start` | prints the sprint issue's number and stops — the planning run records it in the plan and runs `/bp:issue-start` itself |

**Ask (below)** means one AskUserQuestion in the planning run's own thread — the question, its options with the one you recommend marked *(Recommended)*, and the link to what it's about (the plan, or the issue) on its own line at the bottom — and the run waits for the answer; nothing goes to the plan's main thread. Everything filed is held for **one** approval: the planning run's stop covers the issues, the sprint issue and the plan in its body, and *"change X"* edits them in place before any code.

## Step 0 — Resolve the target repo (every orchestration skill starts here)

The first whitespace-delimited token of `$ARGUMENTS` *may* be a registered project name. Decide the target:

```bash
SCRIPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/scripts"; eval "$("$SCRIPTS/config.sh")"
FIRST="$(printf '%s' "$ARGUMENTS" | awk '{print $1}')"
if "$SCRIPTS/target.sh" --list | grep -qxF "$FIRST"; then
  eval "$("$SCRIPTS/target.sh" "$FIRST")"   # explicit target; rest of $ARGUMENTS is the scope spec
  SCOPE="$(printf '%s' "$ARGUMENTS" | cut -s -d' ' -f2-)"
else
  eval "$("$SCRIPTS/target.sh")" || { "$SCRIPTS/target.sh" --list; exit 2; }  # resolve from cwd
  SCOPE="$ARGUMENTS"
fi
```

If the resolver exits non-zero (you're in the hub with no project named and cwd isn't a registered repo), show the project list and ask which one. After this step you have `$TARGET_NAME $TARGET_PATH $TARGET_REPO $TARGET_PROFILE` and `$SCOPE` (the issue numbers and/or a `--label`/`--milestone` selector).

A sprint needs issues on GitHub, so `$TARGET_REPO` must be non-empty. If the target is a doc-only registry entry (no repo), say so and stop. All git/gh below targets the resolved repo: `gh ... -R "$TARGET_REPO"`, `git -C "$TARGET_PATH" ...`.

## Step 1 — Collect the batch

Parse `$SCOPE` into a concrete list of issue numbers. **Inventory only — don't judge or filter yet** (process §1).

- **Explicit numbers** (`709 710 711` or `#709 #710`) — use them verbatim.
- **`--label <name>`** — `gh issue list -R "$TARGET_REPO" --label "<name>" --state open --json number,title`
- **`--milestone <name>`** — `gh issue list -R "$TARGET_REPO" --milestone "<name>" --state open --json number,title`
- **Empty** — ask which issues (numbers, a label, or a milestone).

Then load each issue fully (body + discussion):

```bash
gh issue view "$NUM" -R "$TARGET_REPO" --comments
```

**Start from the build plan, when there is one.** The sprint takes its plan number: the issue is titled `Sprint <n>: <name>` (e.g. `Sprint 6a: Reports you can finalize`), or `Sprint: <name>` when no plan covers it — set it as `$SPRINT_TITLE` for Step 7.5. If the target has a docs home, find the active plan whose next unfiled sprint this batch is, by the backend (`${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` §4): on `mcp`, `list_tree` `$TARGET_DOCS_PATH/build-plans/` and `read_doc` the plan on `$TARGET_DOCS_SERVER`; on `fs`, list `$TARGET_DOCS_HOME/build-plans/` (`ls`, each plan a folder with an `index.md`) and `Read` the plan's `index.md` there — `$TARGET_DOCS_SERVER` is empty on `fs`, so never call it. Its **Why**, **Shape** and **Holds for every sprint** frame Step 2, and the sprint's brief — Aim, Candidates, First, Done when — is the starting scope: the candidates are what the batch should cover (name any that have no issue yet, so they can be filed with `/bp:issue-create` first), a **First** item goes first in the order, and Done when becomes the sprint's goal. If `## Before the next sprint` lists anything not yet done, say so before going on. Never write the plan from here.

Show the user the collected batch (numbered, with titles) and confirm it's the intended set before doing the work.

## Step 2 — Flesh out each issue

Apply the enrichment rubric from `${CLAUDE_PLUGIN_ROOT}/processes/sprint-planning.md` §2–§4 and §6 to **each** issue, in its stated order (push/pull → job story → acceptance criteria → size → dependencies → questions). Search `$TARGET_PATH` for the affected code so sizing and dependency calls are grounded, not guessed. **Flag any issue too vague to implement** — that's a planning-time fix, not an execution-time surprise.

**Sharpen the issue; do not plan the implementation.** This step makes each issue *clear* — its problem, its job story, its acceptance criteria, its size. It does **not** produce file-level steps, an approach, or anything resembling a technical plan. Planning happens exactly once, at `/bp:issue-start` on the sprint parent, when the code is as it will actually be. Writing a plan here means writing it twice and reading a stale one later — that duplication is the specific thing this pipeline is built to avoid.

**Check each issue for anything needing feedback before code.** Per `${CLAUDE_PLUGIN_ROOT}/processes/feedback-before-code.md` — no labels are involved — if an issue in the batch changes the data model, adds a service or major dependency, alters a visual surface that isn't settled with a picture, or changes a prompt, it needs a **Feedback needed** section in its body and, usually, a feedback sub-issue. These attach to the **individual issue**, never the sprint parent. Say so **now**: a schema or prompt decision that surfaces mid-sprint is exactly the one that should have been settled before the shared branch started, because a PR across a whole batch is the worst possible place to argue with it. Ask how they plan to get feedback (never who should give it), add the section now, or defer that issue out of the batch if the decision isn't ready — its Phase-0 feedback runs ahead of that issue's code when `/bp:issue-start` plans the batch.

For a borderline issue whose value is in doubt, pressure-test whether it actually closes the project's push and delivers its pull rather than padding it into the sprint.

## Step 3 — Cross-issue analysis

This is what a sprint adds over planning issues one at a time. Across the whole batch, identify:

- **Redundancies** — issues that overlap or duplicate work on the same surface. Propose merging or dropping the redundant one.
- **Synergies** — issues that share setup, a refactor, or a new abstraction. Sequence them adjacent so the first pays a cost the rest reuse.
- **Conflicts** — issues that touch the same files/components and would collide. Note them; they constrain ordering and parallelism.
- **Order** — dependency-first, then risk-early, then value (process §7). Mark which issues can run in parallel.

## Step 4 — Single-branch delivery risk gate (required, before proceeding)

The whole batch lands on **one branch and one PR**. Before writing anything, surface the risks specific to shipping them together — at minimum:

- **Merge coupling** — does one risky/uncertain issue gate the merge of otherwise-safe ones? (If so, it should probably ship on its own branch.)
- **Migration / schema ordering** — do any issues change data/schema in an order that matters, or in ways that conflict?
- **Review size** — will the combined diff be too large to review well? Where's the natural cut line?
- **Independent-shipping needs** — does anything need to go out behind a flag, or land/revert on its own cadence?
- **Rollback coupling** — if one issue has to be reverted, does it drag the others back with it?
- **File-level collisions** — the conflicts from §3, restated as a single-branch hazard.

Present these plainly and get an **explicit decision**: proceed as one branch, split into sub-batches (each its own sprint/branch), or drop specific issues. **Do not draft the sprint issue until this is settled.** This is the gate the user explicitly wants — never sail past it silently.

## Step 5 — Resolve open questions

Collect every question raised in §2–§4 (process §6). Answer each, or explicitly decide it's out of scope for this sprint. **No open question should remain** — an unresolved question is exactly what stalls autonomous execution later.

## Step 6 — Write the enrichment back to GitHub

For **every in-scope issue**, push the sharpened body (with acceptance criteria) back, after showing the proposed bodies and getting the user's OK:

```bash
gh issue edit "$NUM" -R "$TARGET_REPO" --title "..." --body "..."
```

Issues deferred in §3/§4 stay as they are — list them, don't touch them.

## Step 7 — Draft the sprint issue body and get approval

Fill `${CLAUDE_PLUGIN_ROOT}/templates/sprint-issue.md` — it's an **issue body**, so no frontmatter. Draft it into a scratch file (not the repo) so `gh` can read it:

```bash
BODY="$(mktemp -t sprint-body)"
```

- **Sprint name** — short and descriptive: a milestone/label name, or the theme of the batch. Ask if it's not obvious.
- Fill it per the template: the **Scope**, the **ordered** issue list (each row referencing `#<num>` so GitHub renders the link and the IDs stay extractable) plus sizes + dependency notes, the **cross-issue analysis and single-branch risks** with the decision from §4, all questions/decisions from §5, deferred issues with rationale, and execution notes that apply across the batch.
- Leave the `**Branch:**` line as `<sprint-issue-number>-<slug>` — you don't know the number yet, so write it as `TBD` and fill it in Step 7.5 once the issue exists.

**Show the drafted body and get an explicit "yes, create it".** This *is* the approval gate — the sprint issue only exists once the plan is approved, so there's no draft/approved lifecycle to track afterwards. Do not create the issue until you have that yes.

## Step 7.5 — Create the sprint issue and attach the batch as sub-issues

```bash
gh label create sprint -R "$TARGET_REPO" --color 5319e7 --description "Sprint parent issue" 2>/dev/null || true
URL="$(gh issue create -R "$TARGET_REPO" --title "$SPRINT_TITLE" --body-file "$BODY" --label sprint)"
PARENT="${URL##*/}"
echo "sprint issue #$PARENT — $URL"
```

Then attach every in-scope issue as a sub-issue. The API takes the child's **database id**, not its issue number:

```bash
for n in <the in-scope issue numbers, in priority order>; do
  CID="$(gh api "/repos/$TARGET_REPO/issues/$n" --jq .id)"
  gh api -X POST "/repos/$TARGET_REPO/issues/$PARENT/sub_issues" -F sub_issue_id="$CID" \
    --jq '.number' && echo "  attached #$n" || echo "  ⚠️ could not attach #$n"
done
```

An issue can have only **one** parent — if a child is already in another sprint the call fails. Report which ones failed and carry on; don't abort the rest.

Now fix up the branch line in the body (it needed the issue number):

```bash
SLUG="<kebab slug of the sprint name>"
gh issue edit "$PARENT" -R "$TARGET_REPO" --body "$(gh issue view "$PARENT" -R "$TARGET_REPO" --json body --jq .body | sed "s|^\*\*Branch:\*\* TBD|**Branch:** \`$PARENT-$SLUG\`|")"
```

## Step 8 — Hand off

Output a tight summary:
- The sprint issue URL, its number, and the branch it will use (`<PARENT>-<slug>`).
- The count of issues attached as sub-issues (and any that couldn't be attached).
- One line pointing at the build plan: list the plans by the backend — on `mcp`, `list_tree` `$TARGET_DOCS_PATH/build-plans/`; on `fs`, `ls` `$TARGET_DOCS_HOME/build-plans/`, never the server — and, if an active plan covers this batch's roadmap feature, say the sprint is recorded on it when it runs — `/bp:build-plan <id>` offers it, and a planning run records the sprints it files (cite the plan as a reader URL per `${CLAUDE_PLUGIN_ROOT}/processes/docs-service.md`); if none does, suggest `/bp:build-plan-create "<feature>"`. Never write the plan from here.
- The exact next command:
  ```
  /bp:issue-start $TARGET_NAME <PARENT>
  ```
  It detects the sub-issues, branches once, plans once across the whole batch, and works them in the order this issue states — one branch, one review, one PR.
- A reminder that a true blocker hit during execution gets **commented on the sprint issue** rather than silently worked around.
