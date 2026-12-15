<!-- An architecture decision record: products/<slug>/decisions/YYYY-MM-DD-slug.md in the docs
     service, written with write_doc on the server target.sh resolves ($TARGET_DOCS_SERVER). Never
     committed to the product repo. Add its line to decisions/index.md in the same write.

     THRESHOLD — it is an ADR when it changes the stack, what a person sees or keeps, a cost model,
     or a rule other features must honour. Model-per-prompt choices are registry entries in the
     code, not ADRs. Below the threshold, nothing: ADRs compete with the architecture doc for
     readers, and the threshold is what keeps the series short.

     SIGN-OFF — anyone, agents included, may write `proposed`. Only the builder flips it to `accepted`.
     Agents treat anything not `accepted` as non-binding.

     REVERSAL — a new ADR. The old one gets `status: superseded` and `superseded_by`, and stays.
     Never edit a decision into a different one.

     The Decision is ONE sentence with no code identifiers — if someone outside the code can't read
     it, it isn't the decision yet. Why is the body; everything else is a line or two.
     Frontmatter title is the page heading — no body H1. -->
---
title: "ADR: <the decision, as a noun phrase>"
type: decision
status: proposed                      # proposed | accepted | superseded
owner: <who proposed it>
last_reviewed: YYYY-MM-DD
# supersedes: decisions/YYYY-MM-DD-slug.md       # when this reverses an earlier ADR
# superseded_by: decisions/YYYY-MM-DD-slug.md    # set on the OLD ADR when it is reversed
---

## Status

<proposed | accepted | superseded> — <who>, YYYY-MM-DD

## Context

<2–3 sentences: what forces the decision now — a capability we need, a limit we hit, a rule that
has to be settled.>

## Decision

<One sentence. No code identifiers.>

## Why

<The logic. This is the body: the options that were live, what tipped it, the evidence it rests on.>

## What we gave up

<The honest downside, and the alternatives this closes. An ADR with nothing here wasn't thought through.>

## Links

- Research: <research/<topic>/YYYY-MM-DD-slug.md, or none>
- Issue: #<n>
- PR: #<n>
