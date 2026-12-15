---
description: Close a finished build plan — first reconcile its ledger (patterns across sprints, fired revisit triggers → issues, policy rows, roadmap lines, each on a yes; skippable, the skip recorded), then the plan's PR into main, its decisions promoted or dropped, its preview deleted, the folder archived. Safe to rerun after any step. Target-aware.
argument-hint: "[project] <id>"
allowed-tools: Bash, Read, AskUserQuestion, mcp__docs__list_tree, mcp__docs__read_doc, mcp__docs__write_doc, mcp__docs__move_doc
---

The close-out command for a build plan (`${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md`, read it first — §1 for the four commands and exactly what completion may write; §2 for the rules every one of them holds to). Run it once the plan's main thread (`/bp:build-plan`) has ticked every sprint and says the plan is ready. **Completion is always a human's hand**: nothing here merges, and every write sits behind a yes.

It does two things, in this order:

1. **The reconcile** — the one look back across the whole plan. The ledger holds every finding the plan's reviews left unfixed (`${CLAUDE_PLUGIN_ROOT}/processes/review-by-policy.md` §4). Grouped across sprints, they become **patterns**; each pattern is proposed as an issue to file, a quality-policy row, or a roadmap line, asked one at a time, written only on a yes, and its answer recorded in the ledger's `## Reconcile` section either way. The builder can skip the whole reconcile; the skip is recorded, and completion carries on.
2. **Close-out** — the plan's PR into `main`; once that has merged, its decisions promoted or dropped, its preview deleted, the folder archived.

**Idempotent.** Every step checks before it acts, so a rerun after any step finishes what's left and repeats nothing: a pattern with a `## Reconcile` line is never asked again, an open plan PR is cited not reopened, a promoted ADR is no longer in the plan folder, an archived index line is skipped. The usual shape is two runs — the first reconciles and opens the plan's PR, the second (after the human merges it) promotes and archives.

## Step 0 — Resolve the target and the id

§3 resolves the target and leaves the command's own argument in `$REST`. Here it is a bare-digit id, or empty:

```bash
case "$REST" in
  "")        MODE=list ;;
  *[!0-9]*)  MODE=usage ;;
  *)         MODE=complete; ID="$REST" ;;
esac
echo "mode=$MODE id=${ID:-}"
```

`MODE=usage` → print the command table from §1 and stop. `MODE=list` → Step 1 loads the plans; print the active ones as **id · title · owner** with reader URLs, marking any with no `- [ ]` left as *ready*, and ask which to complete — **one AskUserQuestion** over the ready ids, plus *none*. No ready plan → say so, point at `/bp:build-plan $TARGET_NAME <id>` — it ticks merged sprints — and stop.

Where the docs are, how they're read and written, how they're cited, and what a doc-only target gets: §4. Nothing below repeats it.

## Step 1 — Load the plan, and find this one

§5 loads every plan; §6 finds this one by its frontmatter `id`, resolves `PLAN_BRANCH` and `ON_ORIGIN`, and runs its two guards — the merged-plan-PR check first (a branch GitHub deleted after the plan merged is correctly gone, and completion carries on to Step 6), then the missing-branch guard. `status: archived` → it's already complete; cite it and stop. On a doc-only target say once that there's no repo, so **every** `gh`/`git` call is skipped — Step 2's open-PR check, Step 3's tip checks, duplicate search and issue filing (an issue proposal is offered as *noted* instead), `gh api user` (ask the builder's name), and Steps 4–5 — and the plan completes on the corpus side alone. Never run `gh … -R ""` (§4).

## Step 2 — Refuse if it isn't done

Check in this order — the first that applies is the answer, in one line, then stop:

- **A `- [ ]` line remains** — a sprint, a spike or a checkpoint (`build-plans.md` §2) → *"not finished — <n> step(s) unticked; `/bp:build-plan $TARGET_NAME $ID` ticks any that merged, runs the rest, and takes your report back on a spike."* Never tick from here.
- **Open PRs into the plan** — `gh pr list -R "$TARGET_REPO" --base "$PLAN_BRANCH" --state open --json number,title,url` → name them; a plan with work still landing isn't done.

Undecided plan decisions are **not** asked about here: they gate archiving, not the merge — Step 6 asks, on the run that reaches it.

## Step 2.5 — Was every sprint reviewed?

`/bp:pr` writes a **review receipt** into every PR body it opens or updates: the commit the review covered and its counts, between `<!-- cc-review-receipt -->` markers. Nothing else on GitHub records a review, so this is where a skipped one surfaces — before the plan closes, not after.

```bash
gh pr list -R "$TARGET_REPO" --base "$PLAN_BRANCH" --state merged --limit 500 --json number,title,headRefOid,body \
  | jq -c '.[]' | while read -r pr; do
      B="$(mktemp)"; printf '%s' "$pr" | jq -r .body > "$B"
      printf '#%s %s\n' "$(printf '%s' "$pr" | jq -r .number)" "$("$SCRIPTS/review-receipt.sh" check "$B" "$(printf '%s' "$pr" | jq -r .headRefOid)")"
      unlink "$B"
    done
```

- **Every line `RECEIPT ok`** → say *"every sprint PR carries a review receipt"* in one line and go on. Nothing is written.
- **Any `none` or `mismatch`** → name each by number and title — *none*: no review on record; *mismatch*: commits landed after the review it names. Already answered on an earlier run (a `- review receipts — …` line under the ledger's `## Reconcile`) → say so and go on. Otherwise one AskUserQuestion: *"<k> merged sprint PRs have no matching review receipt (#a none, #b mismatch). Carry on closing the plan?"* — **Carry on, recorded (Recommended)** / **Stop here**. Either way, `read_doc` the ledger and append under `## Reconcile` (the heading at the end of the body if it's missing): `- review receipts — #a none, #b mismatch → carried on | stopped (<who>, YYYY-MM-DD)`, then `write_doc`. **Stop here** ends the run; the next one asks again only if the line says `stopped`.

A plan whose sprint PRs predate receipts shows every one as `none` — that's the answer to record, not a defect to chase.

## Step 3 — Reconcile the ledger

`read_doc` the plan's `ledger.md` (`$DOCS/$ID-$SLUG/ledger.md`; a legacy file-shaped plan has none). Then, in this order:

**1. Already settled?**

- No ledger, or not one row in any table — `## Plan-local rules` included → say *"the ledger is empty — nothing to reconcile"* and go to Step 4. Nothing is written.
- `## Reconcile` holds a `- skipped — …` or a `- reconciled — …` line → it was finished on an earlier run; say so and go to Step 4. **These two lines are the only completion markers** — never re-derive "done" by regrouping the rows, because grouping is judgement and won't come out identical twice.
- Otherwise a run was interrupted mid-way: build the patterns (2) and drop every **row** already named in a `## Reconcile` line's `rows:` list (below) — that answer stands — then group only what's left. Nothing left → append the `- reconciled — …` line (5) and go to Step 4.

**2. Group the rows into patterns.** The reconcile's worth is the grouping — a restated list of rows is a failure. Read every table: `## Deferred`, `## Escalated`, `## Raised`, `## Nits`, `## Pre-existing`, `## Follow-ups`, `## Unclassified`. Each row's branch is in its `instance` cell; map branches to sprints through the plan's sprint lines (`<n>-…` is sprint issue `#n`). Then:

| Pattern | When | Proposed as |
|---|---|---|
| **Recurring class** | the same `class` (or the same shape under different words) in rows from **2+ sprints**, or **3+ rows** in any one section | a **quality-policy row** — class, disposition, reason, reverse-by, revisit-trigger, in `${CLAUDE_PLUGIN_ROOT}/templates/quality-policy.md`'s columns — when the class has no row; an **issue** when the rows are one real defect seen again and again |
| **Fired revisit trigger** | a `## Deferred` row whose `revisit-trigger` has happened — judge it against the plan's Goal and Shape, what its sprints shipped, and the roadmap | an **issue** to do the deferred work |
| **Escalation never answered** | an `## Escalated` class that still has no row in the product policy or the plan-local rules | a **quality-policy row** — the escalation's own proposed disposition |
| **Unfinished work** | `## Raised`, `## Pre-existing`, `## Follow-ups` and `## Unclassified` rows still true at the tip (below — a later sprint may have fixed it) | an **issue**, one per coherent piece of work, rows grouped |
| **A theme** | several patterns that together name something bigger than an issue — a capability the product lacks | a **roadmap line** — rare; never for a single row |

- **Every row belongs to exactly one pattern** — that's how each row's outcome is recorded. Rows that fit nothing above form one last pattern per section — *"Nits ×7, no recurrence"* — proposed as **noted** (nothing to write; the answer is just recorded).
- **A row already fixed** at the plan branch's tip goes into its pattern marked *fixed since*; a pattern that's all fixed-since is proposed as **noted**. "The tip" is `origin/$PLAN_BRANCH` while it exists, else `origin/main` (the plan merged and GitHub deleted the branch); doc-only → no tip check, say so once.
- **No quality policy for the product** (`$POLICY` doesn't exist) → never propose a policy row; propose an **issue** instead — *"write the product's quality policy"* once, carrying the recurring classes as its seed rows — so the builder is never asked to approve a write that can't happen.
- **Plan-local rules** are a pattern of their own: each is proposed for **promotion to the product's policy** (a policy row on a yes) or **dropped** with the plan.

Present the patterns as a short table first — **pattern · rows (by section, count) · sprints · proposed** — biggest first, then ask.

**3. The first question — go through them, or skip.** One AskUserQuestion: *"<p> patterns across <s> sprints from <r> ledger rows. Go through them before closing the plan?"* — **Go through them (Recommended)** / **Skip the reconcile**.

- **Skip** → `read_doc` the ledger, append `- skipped — <who>, YYYY-MM-DD` under `## Reconcile` (add the heading at the end of the body if it's missing), `write_doc`. `<who>` is the builder — `gh api user --jq .login`, or their name if they gave it. Say the rows stay in the archived ledger, unreconciled, then go to Step 4.

**4. One question per pattern**, in the table's order. Show the **exact** text that would be written — the issue's title and body, the policy row as a table row, the roadmap line as it would sit in its section — then **one AskUserQuestion**: **Yes, write it** / **No**. (For a *noted* pattern: **Record it** / **No** — both just record.) Anything the builder types under *Other* is an edit to the proposal: show the edited text and ask again — **a yes is to the exact text that gets written**, never to a paraphrase (§1).

**5. Act on each answer, then record it — before the next question**, so a run that dies mid-way loses no answer:

- **Yes — issue** → write the body to a scratch file, `gh issue create -R "$TARGET_REPO" --title "<title>" --body-file "$BODY"`. No `plan-<id>` label (the plan is closing; this isn't its sprint), no assignee. Outcome: `filed #<n>`.
- **Yes — policy row** → `read_doc` `$POLICY`; append the row to its finding-class table, exactly as shown; `write_doc` (`summary: plan <id> reconcile — <class>`). (Step 2 never proposes a policy row without a policy doc; if it vanished since, say so and record `noted — no quality policy`; never create one here.) Outcome: `policy row added: <class>`.
- **Yes — roadmap line** → `read_doc` `$ROADMAP`; insert the line exactly as shown, where the proposal said it would go; `write_doc`. Nothing else on the roadmap changes. Outcome: `roadmap line added`.
- **Yes — noted** → outcome `noted`.
- **No** → outcome `declined`.

Then `read_doc` the ledger **immediately before** writing and append under `## Reconcile`:

```markdown
- <pattern> — rows: <every row it covers, as section:class:file, comma-separated> → <outcome> (<who>, YYYY-MM-DD)
```

The `rows:` list is what makes a resumed run exact (1): a row named there is never grouped again.

`write_doc` the whole body; `summary: plan <id> reconcile — <pattern>`. On `CONFLICT` re-read and re-apply only that line. A write that fails *after* its issue was filed → record the line on the retry with the issue's number; never file it twice — before filing, look for an **open** issue with **exactly** that title and reuse only that one:
`gh issue list -R "$TARGET_REPO" --state open --search "\"<title>\" in:title" --json number,title --jq '.[] | select(.title == "<title>") | .number'`.
A similar or closed issue is never reused.

When every pattern has a line, append the terminal marker — `- reconciled — <f> filed, <p> policy rows, <r> roadmap lines, <d> declined, <n> noted (<who>, YYYY-MM-DD)` — the same compare-and-set way, then say so in one line — *"reconciled: <f> filed, <p> policy rows, <r> roadmap lines, <d> declined, <n> noted"* — and carry on.

## Step 4 — Where the plan's PR stands (repo targets only)

```bash
gh pr list -R "$TARGET_REPO" --head "$PLAN_BRANCH" --base main --state all --json number,state,url,mergedAt
```

- **A `MERGED` one** → Step 6.
- **An `OPEN` one** → cite it: *"waiting on its merge — run `/bp:build-plan-complete $TARGET_NAME $ID` again once it's in."* Merging it is the human's gate. Stop.
- **None, and `$ON_ORIGIN` is empty** → there is nothing to merge: a legacy file-shaped plan whose sprints went the main route, or a branch already deleted. Say which, and go to Step 6.
- **None, branch on origin** → Step 5. (A closed-unmerged PR doesn't count; say it exists.)

## Step 5 — Open the plan's PR

First, main must already be in the plan — this command never merges:

```bash
git -C "$TARGET_PATH" fetch origin --quiet
git -C "$TARGET_PATH" merge-base --is-ancestor origin/main "origin/$PLAN_BRANCH" \
  || echo "main is not merged into $PLAN_BRANCH"
```

Not an ancestor → *"`main` isn't merged into `$PLAN_BRANCH` — merge it from a checkout (`/bp:issue-start` on any sprint of the plan does this, or by hand) and run `/bp:build-plan-complete $TARGET_NAME $ID` again."* Stop.

Otherwise collect what the body lists. The sprint issues were closed as each sprint merged into the plan (§7), so the PR closes nothing; it lists the **sprint PRs**, and names any sprint issue — or code sub-issue — **still open**, so a gap is seen rather than silently closed:

```bash
gh pr list -R "$TARGET_REPO" --base "$PLAN_BRANCH" --state merged --json number,title,url --jq '.[] | "#\(.number) \(.title)"'
# for each ticked sprint #n: gh issue view "$n" --json state; and its open code sub-issues:
#   gh api "/repos/$TARGET_REPO/issues/$n/sub_issues?per_page=100" --jq '.[] | select(.state == "open" and (([.labels[]?.name] | index("feedback")) | not)) | .number'
```

**Total the spend** (`build-plans.md` §2), from the ticked lines of the plan you read: add up every sprint's ` · $<x>`, and separately every spike's ` · ~$<x> est.`; name each line that says ` · spend not recorded`, or carries no spend at all (a line ticked before spend was recorded), rather than counting it as zero. Checkpoints carry none and aren't named. One line, `$SPEND`:

> **Spend:** $<sprints> across <n> sprints + ~$<spikes> est. across <m> spikes — not recorded: Sprint 1, Spike 3

(drop the spike part when there are none; `not recorded: none` when every line has one). It goes in the PR body below and in the closing re-plan line (Step 7).

**Ask before opening it** — one AskUserQuestion: *Open the plan's PR into `main` now?* — **Yes** / **Not yet**. *Not yet* → stop here; the reconcile is recorded, and the next run offers it again.

Write the body to a scratch file and pass `--body-file` — never `--body` with an inlined heredoc. The body: the plan's **Goal** line; the plan folder's reader URL; the sprint PRs, one line each; `$SPEND`; **Reconcile** — the one-line tally from Step 3 (or *skipped*, or *ledger empty*) and the issues it filed; **Still open** — the sprint issues and code sub-issues that aren't closed, or `none`; the session's PR attribution lines, as `/bp:pr` ends its bodies. No `Closes` lines. Then:

```bash
gh pr create -R "$TARGET_REPO" --base main --head "$PLAN_BRANCH" --title "Build plan $ID: <Title>" --body-file "$BODY"
```

If anything is still open, say so in the hand-off — close it by hand if it's done, or it's work the plan didn't finish. Hand back the PR URL: *"merge it, then run `/bp:build-plan-complete $TARGET_NAME $ID` again."* Stop — nothing else in the corpus changes until the PR is in.

## Step 6 — Promote or drop the plan's decisions

The PR is merged, or there was nothing to merge. Now — and only now — `list_tree` the plan's `decisions/` (folder-shaped plans only; a legacy file has none) and `read_doc` each `*.md`. For every one still `status: proposed`, **one AskUserQuestion** — per ADR, three options: **Promote** (it becomes the product's rule — moved to the product's `decisions/` as `accepted`) · **Drop** (`superseded` in place; it binds nothing from here) · **Leave** (not decided now). Any **Leave** → stop before archiving: *"<file> is still proposed — decide it and run `/bp:build-plan-complete $TARGET_NAME $ID` again"* (the PR is in; nothing is lost). An ADR already `accepted` (the human flipped it in place) is promoted without asking; one already `superseded` is left. Then, for each:

- **Promote** → three writes, each behind a fresh `read_doc`:
  1. `read_doc` the ADR; in the body set `status: accepted` in the frontmatter and the `## Status` line to `accepted — <who>, YYYY-MM-DD`; `write_doc`.
  2. `read_doc` it again for the new token; `move_doc` it to `${PREFIX}decisions/<same filename>`. Then **fix every link the reply lists** — in the moved ADR (its `../` links now resolve from the product's `decisions/`) and in any doc that linked it (the plan's `index.md` Holds line among them) — `read_doc` → `write_doc` each, in this sitting.
  3. `read_doc` `${PREFIX}decisions/index.md` (missing → create it from `${CLAUDE_PLUGIN_ROOT}/templates/decisions-index.md`, comment stripped); add `- [YYYY-MM-DD — <the decision>](<filename>)` under `## Accepted`, replacing a placeholder line if that's all the section holds; `write_doc`.
- **Drop** → `read_doc` the ADR; set `status: superseded` and the `## Status` line to `superseded — dropped at plan complete, YYYY-MM-DD`; `write_doc`. It stays in the plan folder.

An ADR no longer in the folder on a rerun was already promoted; one already `superseded` is skipped.

## Step 7 — Archive

One more AskUserQuestion first — *Archive the plan now?* — it's the last edit the folder ever gets; *not yet* → stop, the promotions stand. When the project has plan environments (its registry entry has an `environments` block: `"$SCRIPTS/target.sh" --json "$TARGET_NAME" | jq -e .environments` — not `plan-env.sh name`, which answers `none` once previews are switched off, while a preview opened earlier still needs deleting), the question says so: *… and delete its preview, `$PLAN_ENV_NAME` (its Worker and its database)?* — the same yes covers both. On yes, write in this order, so a failure part-way leaves the plan active and a rerun finishes the job. **Each step checks first and skips if it's already done:**

1. **Environment** (plan environments only; no `environments` block → skip without a word; `destroy` runs whatever `capabilities.previews` says, and finding nothing to delete is a clean no-op). First, while the plan is still active, so a failure leaves it for the rerun — an archived plan stops at Step 1 and would never get here again:

   ```bash
   "$SCRIPTS/plan-env.sh" "$TARGET_NAME" "$ID" destroy
   ```

   It deletes the plan's Worker and database — those two exact names, nothing else; it refuses a protected name or any other shape (`${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` §8). Already gone → it deletes nothing and says so, which is the skip. It fails → stop here with its message, nothing else archived: fix it (usually the token) and run `/bp:build-plan-complete $TARGET_NAME $ID` again.
2. **Index:** if the plan's line is already under `## Archived` (a rerun), skip. Otherwise move it from `## Active` to `## Archived`, replacing that section's `- none yet` line if it has one. If Active is left empty, give it `- none yet`.
3. **Roadmap:** find the Now row whose Plan cell links this plan (`build-plans/<id>-<slug>/index.md`, or the legacy file) and empty that cell (`| |`). If no row links it (already cleared on an earlier run; the feature moved; it never had a row), skip this and say so. Never touch another cell.
4. **Plan:** in `index.md`, `status: active` → `status: archived`, `last_reviewed:` → today, and `- YYYY-MM-DD — Complete; archived. <$SPEND, without its bold lead>` under Re-plans (a rerun that reaches here without Step 5's total works it out again from the plan, the same way). This is the last edit the plan ever gets.
5. **Ledger:** `ledger.md` (when it exists) gets `status: archived` and today's `last_reviewed`, so it's hidden with its plan. Its rows and `## Reconcile` lines stay as they are. Checkpoints and dropped ADRs stay as they are.

## Step 8 — Hand off

Cite the archived folder as a reader URL and say it stays in `build-plans/`, frozen, hidden from `list_tree` and `search` by default. Give the reconcile's tally and link each issue it filed, each policy row it added (the policy's reader URL) and any roadmap line. With a plan environment, say what `destroy` deleted (`PLAN_ENV_DELETED_WORKER` / `PLAN_ENV_DELETED_DB`) — and that nothing else on the account was touched. List the promoted ADRs as reader URLs. Then, when the branch is on origin, suggest — **never run** — `git push origin --delete "$PLAN_BRANCH"`: the branch is merged and the label on its sprints is the record.
