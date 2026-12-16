<!-- products/<slug>/build-plans/index.md — kept by the build-plan commands. One line per plan, by id.
     Frontmatter title is the page heading — no body H1. sidebar.order 3 puts the folder after
     roadmap and architecture. -->
---
title: Build plans
description: One plan per phase of work, owned by its builder — a goal from the roadmap and the sprints that get there. Archived plans stay here, frozen.
type: index
status: active
owner: <owner>
last_reviewed: YYYY-MM-DD
sidebar:
  order: 3
---

**How a build plan works**

- The builder opens one from a brief — `/bp:build-plan-create "<brief>"` — ideally for a roadmap feature. Each plan gets the next id and a folder, `<id>-<slug>/`: `index.md` (the plan), `ledger.md`, `checkpoints/`, `decisions/`. It also gets a branch, `<prefix><id>-<slug>` (`plan/` by default), and a label, `plan-<id>`, on every sprint filed into it.
- It holds a goal and a checklist of sprints.
- It runs from one main thread — `/bp:build-plan <id>` — which launches each sprint in its own thread and lets go. When a sprint merges and you say so, it ticks it and records what it left behind, then launches the next; an unfiled sprint runs as a planning run that files it. If the plan itself changes, `/bp:build-plan-update <id>` reshapes it and adds a dated re-plan line.
- When every sprint is ticked, `/bp:build-plan-complete <id>` completes the plan: it reconciles the ledger, opens the plan's PR into main, and once that merges, promotes the plan's decisions and archives it. The folder stays here, frozen.
- Plans from before 2026-10-22 are single files, `YYYY-MM-<slug>.md`; the build-plan commands read and pick up both shapes.

## Active

- [<id> - <Plan>](<id>-<slug>/index.md) — <owner>

## Archived

- none yet
