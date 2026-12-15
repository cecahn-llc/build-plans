---
description: Change a build plan — reshape it, add / drop / reorder / re-aim its steps (sprints, spikes, checkpoints) or change a step's kind, change what holds — from the builder's words, with a dated re-plan line; never ticks a sprint (that is /bp:build-plan's job). Target-aware.
argument-hint: "[project] <id> [what changed]"
allowed-tools: Bash, Read, AskUserQuestion, mcp__docs__list_tree, mcp__docs__read_doc, mcp__docs__write_doc
---

A build plan (`${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` §1 — read it first) is the hand-off between sprints, and this command is how it changes shape: a sprint added, dropped, reordered, split, merged or re-aimed; a checkpoint inserted; a rule added to what every sprint holds to; a chore put in front of the next sprint; the goal moved. It takes the change in the builder's words, turns it into edits in the template's terms, shows them, and writes them behind a yes — with a dated line under `## Re-plans` so the next reader knows what moved and why. The line between it and the plan's main thread (`/bp:build-plan`): **the main thread ticks what merged and files what's next; update changes what the plan *says*** — and corrects a tick written wrongly. A tick is never a side effect of an update, and a reshape is never a side effect of a tick — when both are due, run both. This command writes exactly one doc, the plan's `index.md`, and never touches git, GitHub, `ledger.md`, the build-plans index or the roadmap. §2's rules hold throughout.

## Step 0 — Resolve the target and the change

Resolve the target per §3. `$REST` is `<id>`, optionally followed by free text describing the change:

```bash
ID="$(printf '%s' "$REST" | cut -d' ' -f1)"
CHANGE="$(printf '%s' "$REST" | cut -s -d' ' -f2- | sed 's/^[[:space:]]*//')"
case "$ID" in ""|*[!0-9]*) echo "usage"; exit 2 ;; esac   # the id must be bare digits
echo "id=$ID change=$(printf '%s' "$CHANGE" | cut -c1-80)"
```

- **Usage** (no id, or not bare digits) → print the command table from §1 and stop.
- **`$CHANGE` empty** → ask what should change, in the builder's words — a sprint added, dropped, reordered or re-aimed, a checkpoint inserted, a hold or a chore, the goal moved. A long answer can be pasted in the reply, and that reply is `$CHANGE`.

## Step 1 — Load the plans and find this one

§5, then §6: the plan whose frontmatter `id` is `$ID`; no match → list the ids and stop; `status: archived` → it's frozen, cite it and stop. Keep its home (the folder's `index.md`, or the legacy file) and its version.

The plan's branch is named in the hand-off from the plan's own `**Branch:**` line (`/bp:build-plan-create` writes it) — no fetch, no `ls-remote`: this command touches neither git nor GitHub, and §6's resolve and recreate offer are `/bp:build-plan`'s. A legacy file-shaped plan has no such line; say the plan predates branches.

## Step 2 — Read the plan and the change

`read_doc` the plan. Then restate `$CHANGE` as a list of concrete edits in the template's terms (`${CLAUDE_PLUGIN_ROOT}/templates/build-plan.md`) — one bullet per edit, each naming the section and the line:

- **Sprints** — which lines move, split, merge, drop, or change their Aim; which new line appears where, and what its brief holds. An unfiled sprint reads `— not filed yet` with **Aim**, **Candidates**, **First** and **Done when**; a filed one keeps its link and its Aim, nothing more.
- **A spike** — `**Spike <n> — <name>**`, where it goes, and its four lines: **Question**, **How** (what kind of prototype or artifact, and where), **Report back** (the output it must return), **Done when**. If `$CHANGE` doesn't give the first three, ask — a spike without them can't be run by anyone but its author.
- **A checkpoint** — a scenario trial: `**Checkpoint <n> — <name>**` (never filed, so no `— not filed yet`), where it goes, and its lines: **Learn** (the one question), **Trial** (the rough method — who is played, how many runs, what's counted), **Homework** if the builder will owe something before it runs, **Done when:** answered. If `$CHANGE` doesn't give the first two, ask — a checkpoint without them isn't a brief. An older line's **I'll see** / **I'll decide** stay as written unless the builder asks to change them.
- **A kind changed** — *"turn Sprint 4 into a checkpoint"*, *"make 3 a spike"*: the line keeps its number and takes the new kind's lead and fields (§2); an unticked line only, never a filed sprint (its issue would be orphaned — say so and stop). An older plan's `Sprint <n> (checkpoint)` lines are left as they are; a line this command writes uses the new form.
- **`## Shape`** — what it must now say about the cut. Any change to how the work is cut — a split, a merge, an insert, sprints run in parallel, a different order — changes this section deliberately, with the reason, so the next reader inherits it; a change that leaves the cut alone leaves it alone.
- **`## Holds for every sprint`** — a line added or struck. One linked line per rule, never the ADR's content; `read_doc` an ADR before linking it, so the link is real. A hold that needs an ADR that doesn't exist yet is written by `/bp:issue-start` on a sprint of the plan (plan-local) or by a person — say so and leave it.
- **`## Before the next sprint`** — a chore added, or one struck as done; `- none` when clear.
- **The Goal** — the `**Goal:**` line and `## Why`'s Done when, when it moved; the frontmatter `description:` if it no longer fits.

**Numbering** (§2): sprints, spikes and checkpoints share one sequence; numbers never shift and are never reused.

- Split sprint 4 → `4a`, `4b`; insert after 5 → `5b`; append after the last → the next integer no step of any kind has ever had, dropped ones included.
- A reorder moves lines, never numbers — the list order is the plan order, the number is the step's name, and issues cite it.
- A merge keeps the lower number; the other is retired, named in the re-plan line.
- A drop removes the line; the re-plan line records the sprint and its number, so the number stays visibly taken. A ticked sprint is history and is never dropped.

**Flag what the change implies but didn't say**, before showing anything:

- A dropped sprint whose issue is filed and labelled: the issue keeps its `plan-$ID` label and stays on the plan route until someone closes it by hand — this command never edits an issue.
- A re-aimed sprint that's already filed: the Aim line changes here, but the sprint issue is the sprint's plan — say it needs updating to match.
- A reorder that puts a filed sprint after an unfiled one — the filed one may already be started on a branch.
- A sprint the builder says is now filed: recording its number and labelling it is a planning run's (`/bp:build-plan`) — not here. Filed by hand anyway, it's recorded here as a line edit, and labelled `plan-<id>` by hand.
- A change that makes a different sprint the first unticked line — step 5 names it.
- A retitle, a change to the roadmap row, or anything in another doc: out of scope — say so and leave it.

## Step 3 — Show the edits and ask

Show the changed sections as they would read — the whole plan only if asked — and take the builder's reaction in conversation. Apply it, re-show what changed, go round as many times as it takes. Nothing is written in any round. One AskUserQuestion is fine for a genuinely binary choice (split it, or insert after it?); everything else is plain conversation. When the builder has nothing more, ask plainly — *"Write it?"* — and proceed only on an explicit yes. Anything else is another round.

## Step 4 — Write

One `write_doc` on the plan (its `index.md`, or the legacy file), with a fresh `read_doc` immediately before it (§4, `CONFLICT` included):

- the edits as confirmed in step 3
- `last_reviewed:` → today
- one dated line appended under `## Re-plans`: `- YYYY-MM-DD — <one line: what moved>`, with the builder's one or two bullets — their reasons, in their words — as sub-bullets

Never flip a `- [ ]`; never add a `- [x]`; never swap a `— not filed yet` for an issue link; never touch `ledger.md`, `build-plans/index.md` or the roadmap. Change the lines you mean to change and leave every other byte as it was.

## Step 5 — Hand off

Cite the plan as §4 says to cite a doc. Name the branch from the plan's `**Branch:**` line (whether it's on origin isn't checked here) and the label (`plan-$ID`) as the route a sprint filed into this plan takes. Then what comes next:

- If the change made a different sprint next — the first unticked line in plan order — name it.
- A next sprint that's **not filed yet**, or a **checkpoint** → `/bp:build-plan $TARGET_NAME $ID` runs it: a planning run files and plans the sprint (if `## Before the next sprint` isn't `- none`, those come first); a checkpoint run writes the checkpoint. A next **spike** → it's the builder's to run; `/bp:build-plan $TARGET_NAME $ID` shows it and takes the report back.
- Ticks, what shipped, and filing → the plan's main thread, `/bp:build-plan $TARGET_NAME $ID`.
