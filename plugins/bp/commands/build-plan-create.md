---
description: Open a build plan from a brief — the folder, the branch, the label — drafted whole from the brief and iterated with the builder before anything is written. The only command that opens one. Target-aware.
argument-hint: "[project] \"<brief>\""
allowed-tools: Bash, Read, AskUserQuestion, Skill, Agent, mcp__docs__list_tree, mcp__docs__read_doc, mcp__docs__write_doc
---

A **build plan** is the doc a builder owns for one phase of work, and the hand-off between its sprints — its shape, where it lives and the four commands that share it are `${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` (read it first) §1; the rules every one of them holds to are §2. This command references that doc by section and does not restate it. **`/bp:build-plan-create` is the only command that opens a plan.** From a brief it writes the plan folder — `index.md`, `ledger.md` (created empty here and filled by `/bp:review` and the human), and a proposed ADR under `decisions/` for each rule the brief settles — the plan's line in the build-plans index, the Plan cell of one Now row on the roadmap, the `plan-<id>` label and the plan branch (`<prefix><id>-<slug>`, `plan/` by default). The whole plan is drafted and iterated in conversation first; nothing is written before an explicit yes.

## Step 0 — Resolve the target

`${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` §3. `$REST` is the brief — free text, everything the builder knows: what the plan is about, what to take into account, constraints, what's out. It is the source for every section; the roadmap, architecture and ADRs are the context it's drafted against.

- **Empty `$REST`** → ask for it: *what the plan is about, what to take into account, what's out*. A long brief can be pasted in the reply, and that reply is the brief.
- Where the docs are, the read/write contract, how to cite a doc to the human, and what a doc-only target skips: §4.

## Step 1 — Load the plans

§5 — every plan, archived ones included, because the next id depends on all of them.

## Step 2 — Suggest a roadmap item

`read_doc` `$ROADMAP` (if it exists). Match the brief's subject loosely against the Feature cells of the `## Now` and `## Next` tables ("perf" matches "Improving overall performance"). This is a suggestion, never a requirement:

- **One clear Now row** → propose linking the plan to it; its Owner cell is the default owner. The builder confirms in Step 4.
- **Several candidates** → ask which, or none.
- **Only a Next row** → say Next has no Plan column, so the plan can't be linked from the roadmap until the row moves to Now, and that moving it is the roadmap owner's call. Offer to open it unlinked. Never move the row.
- **No row, or no roadmap** → open it unlinked. The goal is only *ideally* a roadmap row.
- **The Now row's Plan cell already links an active plan** → name that plan and ask. The usual answer is `/bp:build-plan-update $TARGET_NAME <that id>` — add the work to that plan — not a second plan.

## Step 3 — Take the next id

One higher than the largest of every `id:` from Step 1 **and** every `N - ` title prefix reserved by a malformed plan, archived plans included, and never reused. With no plans, it's `1`. That number is `$ID` from here on.

## Step 4 — Settle the details in one AskUserQuestion

- **Title**: proposed from the brief's subject, short (*Improving overall performance* → *Overall performance*). The doc's title is `<id> - <Title>`; the slug is the title lowercased and kebab-cased; the folder is `<id>-<slug>`.
- **Owner**: whoever is running this. Offer the row's Owner as the index and roadmap label (e.g. `<initials>`), and the frontmatter `owner:` in the corpus's lowercase-first-name form (e.g. `<first-name>`). Confirm both together. Never guess a teammate.
- **Goal**: one line, proposed from the brief as an outcome — using the row's "How it moves the KRs" phrase when there is a row.
- **Roadmap link**: the row from Step 2, or unlinked.
- **Already filed**: the issue numbers of any sprints the brief says exist (confirm each with `gh issue view <n> -R "$TARGET_REPO" --json title,url,state`; skip on a doc-only target), and whether each should carry the `plan-$ID` label — a sprint already started on a branch off main (`git -C "$TARGET_PATH" ls-remote --heads origin "$n-*"` finds one) stays on the main route; say so and leave it unlabelled.

```bash
SLUG="$(printf '%s' "$TITLE" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//')"
eval "$("$SCRIPTS/target.sh" "$TARGET_NAME")"   # a fresh shell: the prefix (TARGET_PLAN_BRANCH_PREFIX) comes with the target
. "$SCRIPTS/plan-branch.sh"; BRANCH="$(plan_branch_name "$ID" "$SLUG")"   # <prefix><id>-<slug> — the registry's plan_branch_prefix, plan/ by default
echo "id=$ID slug=$SLUG folder=$DOCS/$ID-$SLUG prefix=$TARGET_PLAN_BRANCH_PREFIX branch=$BRANCH label=plan-$ID"
```

## Step 5 — Draft the whole plan from the brief

Read first: **any doc the brief names** — an exploration, a research round, a design doc — `read_doc` it on `$TARGET_DOCS_SERVER` (for a brand-new product the exploration is usually the only context there is, and the brief should point at it); then the roadmap row (if any), `architecture.md`, the accepted ADRs (`decisions/index.md` → `## Accepted`), and `$POLICY` if it exists — its trade-off principles shape what's deliberately not in the plan, and its finding classes are a Holds line. Then draft **every** section of `${CLAUDE_PLUGIN_ROOT}/templates/build-plan.md` from the brief and show it whole:

- **Why** — today, what this gets us (tied to a KR when there's a row), and the plan's Done when.
- **Shape** — the order and its logic, why the sprints split where they do, what may run in parallel, and what's deliberately not in this plan. This is the section a later re-plan most needs, so take the builder's reasons from the brief rather than inventing them — and ask where the brief is silent.
- **Holds for every sprint** — the accepted ADRs and working agreements every sprint plan must start from, one linked line each; the quality-policy line; the `ledger.md` line.
- **Before the next sprint** — anything that gates the first `/bp:sprint-plan`, or `- none`.
- **Sprints** — the plan's steps, in order, numbered in one sequence whatever their kind (`build-plans.md` §2):
  - A **filed** sprint: `- [ ] **Sprint <n> — <name>** — [#<n>](<url>)` with the builder's short name or the issue title trimmed, plus its **Aim**.
  - An **unfiled** sprint: `- [ ] **Sprint <n> — <name>** — not filed yet` with **Aim**, **Candidates** (with first-guess sizes), **First** (a prerequisite, if any) and **Done when**.
  - A **spike**: `- [ ] **Spike <n> — <name>**` with **Question**, **How** (what kind of prototype or artifact, and where), **Report back** (the output it must return) and **Done when**. Propose one wherever the brief names something to try in a prototype before product code — a direction to explore, a layout to click through, an approach to prove out. No issue is ever filed for it.
  - A **checkpoint** — a scenario trial: `- [ ] **Checkpoint <n> — <name>**` (never filed, so no `— not filed yet`) with **Learn** (the one question), **Trial** (the rough method — who is played, how many runs, what's counted; its run designs it in full and asks before playing anything), **Homework** when the builder will owe something before it runs, and **Done when:** answered. Propose one wherever the brief names a decision the later sprints depend on that an agent playing users through what's built can inform — a flow to play through, a number to hit, a schema to sign off.

Don't copy issue content in.

**Plan-local ADRs — for the decisions the brief already settles.** For each decision the brief settles that clears the ADR threshold in `${CLAUDE_PLUGIN_ROOT}/templates/adr.md` — it changes the stack, what a person sees or keeps, a cost model, or a rule other features must honour — draft an ADR from that template and show it beside the plan: `status: proposed`, owner as in Step 4, today's date, the **Decision** one sentence with no code identifiers, **Why** and **What we gave up** from the brief's own reasons (ask where it gives none — never invent them), **Links** pointing at the brief's sources. Its file will be `decisions/YYYY-MM-DD-<slug>.md` in the plan folder, and its Holds line becomes `- <the rule> — [ADR](decisions/<file>) (\`proposed\`)`. A decision below the threshold stays a plain Holds line. A brief that settles none gets no ADRs, and nothing is written under `decisions/`. If the draft carries more than a handful, say so — the brief may be a design doc in disguise.

## Step 6 — Iterate until it's right — then ask for the yes

Show the draft and take the builder's reaction in conversation: *"split sprint 2"*, *"add a checkpoint after the schema lands"*, *"try the layout as a spike first"*, *"that's out of scope"*, *"the order is wrong — money in before the spine"*. Each drafted ADR is confirmed or demoted on its own: *"that one's just a Holds line"* demotes it — it isn't written, and its Holds line loses the link. Apply it, **re-show the sections that changed** (the whole plan again only if they ask), and go round as many times as it takes. Nothing is written in any round. When the builder has nothing more, ask plainly — *"Write it?"* — and proceed only on an explicit yes. Anything else is another round.

## Step 7 — Write — only after that yes

In this order, so a failure part-way leaves nothing dangling that a rerun can't finish:

1. **The plan.** Fill `${CLAUDE_PLUGIN_ROOT}/templates/build-plan.md` with its leading `<!-- … -->` comment stripped, and write it to `$DOCS/$ID-$SLUG/index.md`. Fill `id`, `title: <id> - <Title>`, `description: <owner label>'s build plan for <subject> — <what it gets us, in a phrase>.`, `status: active`, `owner`, today's `last_reviewed`, the goal, `**Branch:** $BRANCH`, the `**Preview:** <url>` line when the project has plan environments (`eval "$("$SCRIPTS/plan-env.sh" "$TARGET_NAME" "$ID" name)"` — `PLAN_ENV=none` → drop the line; otherwise `$PLAN_ENV_URL`, which needs no cloud call), the `**Roadmap item:** [<feature>](../../roadmap.md)` line (drop it when unlinked), every section as confirmed, and `- YYYY-MM-DD — Plan opened.` Create it with `version: "new"` (on `fs`, refuse if the file exists). If `write_doc` reports the path exists, stop and say so rather than overwrite it.
2. **The ledger.** Fill `${CLAUDE_PLUGIN_ROOT}/templates/plan-ledger.md` (comment stripped; `owner`, today's `last_reviewed`) and write it to `$DOCS/$ID-$SLUG/ledger.md` with `version: "new"`. Both tables stay empty.
3. **The plan's ADRs** (only those the builder confirmed). Each to `$DOCS/$ID-$SLUG/decisions/YYYY-MM-DD-<slug>.md` with `version: "new"`, from `${CLAUDE_PLUGIN_ROOT}/templates/adr.md`, its comment stripped, `status: proposed` — never `accepted`, and never the product's `decisions/`: promoting or dropping them is completion's (`/bp:build-plan-complete`, Step 6), with a human's yes. No line in the product's `decisions/index.md`.
4. **The index.** `read_doc` `$DOCS/index.md`. Under `## Active`, replace the placeholder — `- none yet`, or the template's literal `- [<id> - <Plan>](<id>-<slug>/index.md) — <owner>` line (older scaffolds say `(<file>.md)`) — or else append `- [<id> - <Title>](<id>-<slug>/index.md) — <owner label>`. Write.
5. **The roadmap** (linked plans only). `read_doc` it again. On the feature's Now row, set **only** the Plan cell to `[<id> - <Title>](build-plans/<id>-<slug>/index.md)`, then write.
6. **The plan's environment** (projects with a registry `environments` block only — `PLAN_ENV=none` → skip without a word). Before the branch exists, so the branch's first deploy lands on the plan's own database rather than a shared one — `${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` §8:

   ```bash
   "$SCRIPTS/plan-env.sh" "$TARGET_NAME" "$ID" ensure
   ```

   It creates the database `<project>-plan-<id>`, applies every migration, and runs the project's seed on a new one. It asks nothing: the yes for the plan covers it, and it never touches a name the plan doesn't own. It fails (no token, a token that sees more than the one account, a failed migration) → say so in one line with its message, and carry on to the branch; the plan's first runner start runs `ensure` again, and so can you. Never block opening a plan on it.

7. **GitHub** — skip all of this on a doc-only target and say so once. The label, then the branch — born on origin from `main`, nothing local:

   ```bash
   gh label create "plan-$ID" -R "$TARGET_REPO" --color 1d76db --description "Sprint of build plan $ID" 2>/dev/null || true
   eval "$("$SCRIPTS/target.sh" "$TARGET_NAME")"; . "$SCRIPTS/plan-branch.sh"   # the prefix, in this shell too
   BRANCH="$(plan_branch_name "$ID" "$SLUG")"; [ -n "$BRANCH" ] || { echo "no plan branch name — stop"; exit 2; }
   git -C "$TARGET_PATH" fetch origin main --quiet \
     && git -C "$TARGET_PATH" push origin "origin/main:refs/heads/$BRANCH"
   ```

   A push refused because the branch exists is a rerun — say so and carry on. Then, for each already-filed sprint the builder confirmed in Step 4 for labelling: `gh issue edit "$n" -R "$TARGET_REPO" --add-label "plan-$ID"`. Nothing else gets the label.

## Step 8 — Hand off

Cite the plan folder (`index.md` and `ledger.md`), each plan ADR written, the index and the roadmap as §4 says to cite a doc. With a plan environment, give its preview URL and what `ensure` reported (created, migrations, seed — or why it failed); the Worker appears at that URL once the plan branch's first deploy runs. Name the branch (`$BRANCH` on origin) and the label (`plan-$ID`, on the sprints just labelled), and say that **sprints filed later get the label when their planning run records them** — never retroactively. Then end on the one next step — **`/bp:build-plan $TARGET_NAME $ID`, run from the session that should be the plan's main thread** (this one, if you'll run the plan from here). It runs the first sprint — or the set the In parallel line names with it — each in its own thread: a filed sprint as a sprint run, an unfiled one as a planning run that files and plans it, a checkpoint as a checkpoint run. Each asks you in its own thread — plan approval, testing — and when you tell the main thread a sprint is done, it ticks it and launches the next. **"Keep going" after this command means that one step — never building a sprint in this session** (the plan's Holds say so).
