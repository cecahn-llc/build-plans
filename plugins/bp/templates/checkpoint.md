<!-- A checkpoint: products/<slug>/build-plans/<id>-<slug>/checkpoints/YYYY-MM-DD-<slug>.md in the
     docs service. A SCENARIO TRIAL — an agent plays users through what's built and brings back
     findings, options and a recommendation. Written by the checkpoint's run (or a person following
     processes/build-plans.md §8) in two passes, and linked from the checkpoint's line in the plan's
     index.md as soon as the first pass is written:

       1. Trial design — written first, `status: designing`. The builder approves it, and confirms
          the Homework is done, before any scenario is played.
       2. Everything after it — written once the trial has run, `status: open`.

     INTENT — the one doc a human reads to make one decision the plan can't go on without. Everything
     the decision rests on is in it, embedded rather than linked: screenshots uploaded with the docs
     service's upload_image, the prototype URL, the numbers. The answer can be one line from a phone.

     The human writes the Decision and flips `status: answered`; that is what ticks the step. A
     checkpoint is frozen once answered: never edited, never reopened — a new question is a new
     checkpoint.

     Frontmatter title is the page heading — no body H1. -->
---
title: <the question, as a short phrase — e.g. "Does the agenda sell?">
description: <what is being decided, in a phrase>
type: checkpoint
status: designing                     # designing | open | answered
owner: <who wrote it>
last_reviewed: YYYY-MM-DD
---

**Checkpoint:** <n>

## Trial design

<!-- Pass one, at launch. Written before anything is played, and approved by the builder. -->

- **Learn:** <the one question, from the plan line>
- **Prototype:** <the plan's preview URL> at the plan branch's tip. <If what the trial needs isn't
  built yet, or there's no preview, say so here — never a stand-in.>

### Scenarios

<!-- One per person played. Each different on purpose: the one who says yes, the one who turns
     something down, the one who arrives with their own idea. -->

1. **<who>** — <what they want>. Says: "<their opening, in their words>". Pushes back on: <what, and
   when>.
2. **<who>** — …

### What's counted

- <each thing the trial counts, per scenario — these become the Numbers table's rows>

### What would change the recommendation

- <the result that would point one way, and the result that would point the other>

### Homework

<!-- What the builder must do before the trial can run: the plan line's Homework, plus anything this
     design needs. Each item checkable. Or `none`. -->

- [ ] <e.g. "sign-in is off on the preview">

### The caveat

<what an agent playing a user can and can't tell us — e.g. "the person is an agent, and some of its
reactions are scripted: the yes rate says nothing about real people; how the product behaves does">

## What happened

<!-- Pass two, once the design is approved and the trial has run. -->

- **Prototype:** <URL> at `<commit>`. Nothing was built or deployed for this checkpoint.
- **Sessions:** <a link to each scenario's session, where the product keeps one — and how it went, in
  a line>

### Numbers

<!-- One column per scenario, one row per thing the design said it would count. The caveat sits here,
     beside the numbers it qualifies. -->

| | <scenario 1> | <scenario 2> | <scenario 3> | Total |
|---|---|---|---|---|
| <counted thing> | | | | |

- **Caveat:** <the caveat, one line>

### <a finding, as a short heading>

<!-- One section per finding. What was seen, in a sentence or two; the screenshot that shows it. When
     it's a fault, the cause traced to the code — the file and the function. A judgment ("not much
     spread") needs no cause. -->

<what was seen>

- **Cause:** `<file>` — `<function>`: <what it does that produces this>

![<what it shows>](<upload_image URL>)

### Smaller things seen on the way

- <wording glitches, a mislabel — kept apart from the decision>

## What I'm deciding

<one line>

## Options

- **<option A>** — <what it means>. *Reversal cost:* <what undoing it costs later>
- **<option B>** — <what it means>. *Reversal cost:* <…>

## Recommended default

<which option, and why — one or two lines, resting on what happened>

## Decision

<!-- The human writes this, then sets `status: answered`. Empty until then. -->
