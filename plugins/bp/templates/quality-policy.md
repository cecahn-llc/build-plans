<!-- A product's quality policy: products/<slug>/quality-policy.md in the docs service. Normative,
     beside architecture.md (sidebar.order 2 ties with it; the reader orders by name within a tie,
     so Architecture stays first).

     INTENT — what this product is at this stage, what we deliberately don't harden yet, and a
     standing disposition for every class of review finding. /bp:review applies it mechanically: a
     finding that matches a row is fixed, deferred to the plan's ledger, escalated or blocked by
     that row, without asking anyone. The ONLY thing a review escalates on its own is a class of
     finding with no row — one message per class, never per instance.

     Rows are added by the human, when an escalation is answered. No command writes this doc. A
     build plan may extend or override rows for its own sprints in its ledger.md.

     Write for a scan. Frontmatter title is the page heading — no body H1. -->
---
title: Quality policy
description: <what this product is at this stage, and what a review fixes, defers, escalates or blocks — the bar /bp:review applies.>
type: policy
status: active
owner: <owner>
last_reviewed: YYYY-MM-DD
sidebar:
  order: 2
---

## Stage & stakes

- **Tenancy:** <single-tenant · multi-tenant · one deployment per customer>
- **Users:** <who uses it today, and how many — "me and one tester" is an answer>
- **Catastrophic:** <the one or two things that are actually unrecoverable — lost customer data, a leaked secret, a charge we can't reverse. Everything else is a retry.>

## Definition of done

- Every acceptance criterion is **verified with a receipt** — a browser screenshot, or a test command and its exit code. A criterion that came up short is reported as short, never rounded up.
- **Nothing outside the issue's scope changed.** Scope that narrowed since the plan is named in the verdict.
- **No test deleted or weakened** to make the build pass.

## Trade-off principles

<!-- One line each: the goal we favour, why, and the trigger that ends it. A principle with no
     expiry is a value, not a trade-off — it belongs in architecture.md. -->

- **Speed over robustness** — one tenant, one user; a failure costs a retry, not a customer. *Expires when* the second tenant signs.
- **Keep the codebase small** — three similar lines beat a premature abstraction while the shape is still moving. *Expires when* the third copy is written.

## Finding classes

<!-- disposition: auto-fix (the review fixes it in its own commit) · defer (recorded in the plan's
     ledger with the rule applied; never reported) · escalate (reported; needs a decision) · block
     (the review fails on it). reverse-by: what undoes the disposition's cost later. -->

| class | disposition | reason | reverse-by | revisit-trigger |
|---|---|---|---|---|
| Concurrency in a single-tenant request path | defer | one caller at a time; a race needs two | a lock or a transaction at the call site | the second tenant |
| Retries — one on an engine step, none on an internal call | auto-fix | the rule is settled; applying it is mechanical | — | — |
| Schema, public contract, new dependency, data deletion, external side effect | escalate | reversal costs more than a review can judge | — | — |
| A weakened or deleted test | block | the receipt is gone | restore the test | never |

A class with no row escalates as a new class — one message per class, never per instance.

## Reviewer calibration

- **Important** = breaks behaviour, leaks data, or blocks rollback. Nothing else is.
- **Nit** = style, naming, a refactor. At most **five** reported; the rest are counted.
- A **repeated pattern** is reported once, with its count — never once per instance.
- **Pre-existing** = already on `main` before the branch. File an issue; don't fix it here.
- Every behaviour claim cites `file:line`.
