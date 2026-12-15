<!-- A build plan: products/<slug>/build-plans/<id>-<slug>/index.md in the docs service. The plan
     is the index of its own folder:

       <id>-<slug>/index.md       this doc
       <id>-<slug>/ledger.md      plan-local review rules, every finding /bp:review left unfixed, the reconcile
       <id>-<slug>/checkpoints/   one doc per checkpoint, YYYY-MM-DD-<slug>.md
       <id>-<slug>/decisions/     plan-local ADRs — `proposed`, binding inside this plan only,
                                  promoted to the product's decisions/ (or dropped) at completion

     Each plan has a branch, <prefix><id>-<slug> on origin (plan/ unless the registry sets plan_branch_prefix), that its sprints branch from and merge
     to, and a label, plan-<id>, on every sprint filed into it. Plans from before 2026-10-22 are
     single files, build-plans/YYYY-MM-<slug>.md; every command reads both shapes.

     INTENT — one plan per phase of work, owned by its builder. It is the hand-off between sprints:
     everything a model needs to write the NEXT sprint without the conversation that shaped this
     one — the goal and why, how the work is cut and why, the rules every sprint holds to, what each
     shipped sprint left behind, and a brief for each sprint not yet filed.

     What it is not: the sprint's own plan. A filed sprint's scope, order, risks and decisions live
     in its GitHub sprint issue; once a sprint is filed, its brief here shrinks to the Aim line and
     the link. Nor is it the why of a decision — that is an ADR, linked from "Holds for every sprint".

     Written only by the build-plan commands:
       - `/bp:build-plan-create` creates the folder — this doc and ledger.md — with the next `id:`
         (one higher than any plan in the product, archived included; never reused), the title
         `<id> - <Title>`, the branch and the label
       - `/bp:build-plan-update` changes the plan itself — Shape, the sprints and their briefs,
         checkpoints, Holds, "Before the next sprint" — and adds a dated re-plan line. It never
         ticks
       - `/bp:build-plan` runs the plan from its main thread: it ticks each sprint that merges into the
         plan branch and records what it left for what follows; its planning runs file unfiled
         sprints, record their numbers and label them. When every sprint is ticked it points at
         /bp:build-plan-complete
       - `/bp:build-plan-complete` completes the plan: it reconciles the ledger (skippable, the skip
         recorded), opens the plan's PR into main, and once that has merged promotes or drops each
         plan-local ADR and sets `status: archived`. The folder stays, frozen, and is never edited
         again

     Write for a scan: bullets, one fact each, bold lead-ins. Say why in a clause, not a paragraph.
     Link out for detail (issues, PRs, ADRs). A plan that runs past about two screens per section is
     retelling — move the detail to where it lives and link it.

     A plan's steps are SPRINTS, SPIKES and CHECKPOINTS, numbered in one sequence from 1 in plan
     order (processes/build-plans.md §2). A step split or inserted later takes a letter (4a, 4b; 5b
     after 5) so later numbers never shift, and a number is never reused — issues, PRs and ADRs cite
     them.
       - SPRINT: its own thread through the full pipeline, ending in the builder's test.
       - SPIKE: the builder tries something elsewhere — a prototype, often in another repo — and
         reports back. Nothing is launched or filed for it; the plan waits until it's ticked with
         the decision, the link and an estimated spend.
       - CHECKPOINT: a scenario trial — an agent plays users through what's built and writes one
         doc into checkpoints/; done when the human has answered it. Designed twice: the line says
         what to learn and roughly how, the run designs it in full and stops once for approval.
         Its optional Homework is named one step early.
     Older plans write a checkpoint as `Sprint <n> (checkpoint)`, or with I'll see / I'll decide;
     both are read as they are (I'll see = Trial, I'll decide = Learn), never converted.
     A ticked step shows its spend after its link (` · $<n>`, ` · ~$<n> est.` for a spike).

     No standing open-questions list. A choice a sprint must make is settled at its /bp:sprint-plan.

     Frontmatter title is the page heading — no body H1. -->
---
id: <n>
title: <n> - <Title>
description: <owner>'s build plan for <roadmap feature> — <what it gets us, in a phrase>.
type: build-plan
status: active                        # active while building; archived at completion
owner: <owner>
last_reviewed: YYYY-MM-DD
---

**Goal:** <one line — what is true when every sprint is ticked>

**Branch:** <prefix><id>-<slug>

**Preview:** <URL — the plan's own Worker and database, from `plan-env.sh name`; drop this line when the project has no `environments` block>

**Roadmap item:** [<feature>](../../roadmap.md)

## Why

- **Today:** <what's wrong or missing, in one line>
- **This gets us:** <the outcome, tied to the KR it moves>
- **Done when:** <the observable test for the whole plan>

## Shape

How the work is cut, and why. A re-plan changes this deliberately or not at all.

- **Order:** <the sequence and the logic behind it — e.g. "the spine, money in, money out, then the surfaces that make it usable">
- **Why these cuts:** <why sprints split where they do — one bullet per non-obvious split>
- **In parallel:** <which sprints may run side by side, and why that's safe — or "none". Named sprints run as lanes under `/bp:build-plan`: each its own worktree and session, merged into the plan branch one at a time — so name only sprints that touch different surfaces>
- **Not in this plan:** <what's deliberately left out, and where it goes instead>

## Holds for every sprint

The rules each sprint plan starts from. One line each, linked — never restate the ADR.

- <rule> — [ADR](../../decisions/YYYY-MM-DD-<slug>.md)
- <plan-local rule> — [ADR](decisions/YYYY-MM-DD-<slug>.md) — proposed; binds inside this plan, promoted at completion
- <working agreement — e.g. one branch, one review, one PR per sprint>
- **The main thread never builds a sprint.** Sprints run only as runner sessions through `/bp:issue-start` → `/bp:review` → `/bp:pr` — never as subagents, never without `/bp:review`. "Keep going" in the plan's main thread means tick, launch or resume (`/bp:build-plan`).
- Review findings follow the product's [quality policy](../../quality-policy.md); this plan's own rows, and every finding its reviews left unfixed, are in [ledger.md](ledger.md)

## Before the next sprint

Chores and checks that must happen before the next `/bp:sprint-plan` — a promote, a seed, a person
judging something on staging. Rewritten at each re-plan; `- none` when clear.

- <chore — who does it>

## Sprints

<!-- One list of steps, in plan order — the heading stays "Sprints" so every plan reads alike.
     Shipped:    ticked and linked, its spend after the link, plus 0–3 "Left for what follows"
                 bullets — the facts a later step needs: a migration number, a pattern to reuse, a
                 prerequisite it created, something it deferred. Not a changelog.
     Filed:      linked, plus its Aim line. The sprint issue holds the rest.
     Unfiled:    the brief /bp:sprint-plan starts from.
     Spike:      what the builder tries elsewhere and what comes back. Ticked from their report:
                 the decision and its link as Left for what follows, the spend as an estimate,
                 and a plan-local ADR linked when the report picks one direction over another.
     Checkpoint: a scenario trial for a decision the plan can't go on without. "Learn" is the one
                 question; "Trial" is the rough method — who is played, how many runs, what's
                 counted — which the run designs in full and has approved before it plays anything;
                 "Homework", when there is any, is what the builder owes before it runs. It's never
                 filed: the line ends at its name until the run designs it, then links its doc —
                 ` — [<name>](checkpoints/YYYY-MM-DD-<slug>.md)` appended — and it is ticked when
                 that doc's status is `answered`. -->

- [x] **Sprint 1 — <name>** — [#<n>](<url>) · [PR #<pr>](<url>) · $<dollars>
  - **Left for what follows:** <fact a later step needs>
- [ ] **Sprint 2 — <name>** — [#<n>](<url>)
  - **Aim:** <what it makes possible, one line>
- [ ] **Spike 3 — <name>**
  - **Question:** <what it settles, in a line>
  - **How:** <what kind of prototype or artifact, and where — e.g. "a clickable prototype in the proto hub">
  - **Report back:** <the output it must return — the decision, a link to the prototype, what was learned>
  - **Done when:** <observable — e.g. "a direction is chosen and the prototype is linked">
- [ ] **Checkpoint 4 — <name>**
  - **Learn:** <the one question, in a line>
  - **Trial:** <the rough method — who is played (e.g. "three customers: one sure, one who turns down the first pitch, one with options in mind"), how many runs, what's counted>
  - **Homework:** <optional — what the builder owes before it runs, e.g. "seed two real accounts">
  - **Done when:** answered
- [ ] **Sprint 5 — <name>** — not filed yet
  - **Aim:** <what it makes possible, one line>
  - **Candidates:** <issue> (S) · <issue> (M) · <issue> (L) — sizes are first guesses
  - **First:** <a prerequisite that must land at its start, if any>
  - **Done when:** <observable>

## Re-plans

- YYYY-MM-DD — Plan opened.
