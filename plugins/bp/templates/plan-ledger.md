<!-- A build plan's ledger: products/<slug>/build-plans/<id>-<slug>/ledger.md in the docs service.
     Created empty by /bp:build-plan-create, beside the plan's index.md.

     INTENT — the plan's whole quality record: nothing a review saw and didn't fix lives only in
     tmp/. Plan-local rules extend or override the product's quality-policy.md for this plan only —
     a row the human adds when a review escalates a class that matters only here. Every other table
     is written by /bp:review on the plan's branches, one section per kind of unfixed finding
     (review-by-policy.md §4), keyed `section · class · file · branch` so a rerun never duplicates a row.

     WRITTEN FOR GROUPING, NOT READING. Rows are terse and uniform so /bp:build-plan-complete's
     reconcile can group them across sprints — a class seen in five sprints is a missing policy
     row; a fired revisit-trigger is an issue to file. Nobody reads these tables row by row.

     ## Reconcile is written by /bp:build-plan-complete only: one line per pattern with its outcome,
     or one line saying the reconcile was skipped, by whom and when. Older ledgers lack the newer
     sections — writers add a missing heading at the end of the body.

     Every table starts empty. Frozen with the plan at completion. Frontmatter title is the page
     heading — no body H1. -->
---
title: Ledger
description: This plan's own review rules, every finding its reviews left unfixed, and how completion reconciled them.
type: ledger
status: active
owner: <owner>
last_reviewed: YYYY-MM-DD
---

## Plan-local rules

Extends or overrides the product's [quality policy](../../quality-policy.md) for this plan only. Same columns; a class named here wins over the product's row.

| class | disposition | reason | reverse-by | revisit-trigger |
|---|---|---|---|---|

## Deferred

Written by `/bp:review`, one row per deferred finding. `instance` is `file:line @ sha7, branch`.

| date | class | instance | rule applied | revisit-trigger |
|---|---|---|---|---|

## Escalated

Written by `/bp:review`: a class with no policy row, one row per escalation (instances grouped in the cell).

| date | class | instance | note |
|---|---|---|---|

## Raised

Written by `/bp:review`: Important findings it reported and didn't fix.

| date | class | instance | note |
|---|---|---|---|

## Nits

Written by `/bp:review`: every nit it didn't fix — all of them, not just the five the report lists.

| date | class | instance | note |
|---|---|---|---|

## Pre-existing

Written by `/bp:review`: problems in code the branch touched but didn't introduce.

| date | class | instance | note |
|---|---|---|---|

## Follow-ups

Written by `/bp:review`: "worth an issue" notes — work outside the branch's scope.

| date | class | instance | note |
|---|---|---|---|

## Unclassified

Written by `/bp:review` when the product has no quality policy: findings it didn't fix, unsorted.

| date | class | instance | note |
|---|---|---|---|

## Reconcile

Written by `/bp:build-plan-complete`: one line per pattern — `- <pattern> — <rows> → <outcome> (<who>, YYYY-MM-DD)` — or `- skipped — <who>, YYYY-MM-DD`.
