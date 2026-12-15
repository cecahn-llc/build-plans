<!-- The one issue body template. Every issue uses this — there are no per-kind templates.

     This is a Shape Up pitch: problem → appetite → solution → rabbit holes → no-gos, in that order,
     because each section constrains the next. Plus two sections that record thinking we used to do
     and throw away: what we ruled out, and the case against doing this at all.

     WRITE IT SO A TEAMMATE CAN ARGUE WITH IT. That means concrete enough to disagree with. Say what
     will be different — which surfaces the change lands on, what else has to move. Do NOT write
     implementation steps: no file paths, no function names, no "then we'll refactor X". The plan
     comes later, at /bp:issue-start, and lands as a comment. The test is whether someone who has never
     opened the codebase can follow it AND whether someone who has could pick it up.

     Delete any section marked optional when it has nothing to say. A section with one honest line
     beats a section padded to look filled. -->

## The problem

[2–4 sentences in plain language. What can't someone do today, or what's painful / risky / slow
about how they do it now? Be concrete — who hit this, when, and what they did instead. The "someone"
can be a teammate: the developer, the on-call, the reviewer, the person onboarding.]

<!-- OPTIONAL — a job story, when there is a real trigger to name:
       **Job story:** When \<situation/trigger>, I want \<capability>, so I can \<outcome>.
     Lead with the SITUATION, not a persona: "When I'm reviewing a candidate on my phone between
     meetings" beats "As a recruiter". The trigger is the part that gets forgotten and the part that
     determines the solution.

     If you can't name a real trigger, LEAVE IT OUT. A reverse-engineered job story is ceremony, and
     it reads as ceremony. Its absence is also a signal worth noticing: work with no describable
     trigger is often work nobody asked for.

     FIXING A BUG? The repro is the story — instead write:
       **Steps to reproduce:** 1… 2… 3…   **Expected:** …   **Actual:** …
       **Evidence:** a screenshot, recording, or the verbatim error/log in a fenced block (required —
       "it doesn't work" with nothing attached is a rumour, not a bug report). -->

## Why now

[OPTIONAL. What makes this worth doing at this moment rather than later. Omit for a clear bug. If the
honest answer is "it's been annoying for a while," write that — then it probably isn't urgent, and
saying so is the point.]

## Appetite

\<XS | S | M | L | XL> — [one line on why that's the budget]

<!-- A BUDGET, not an estimate: how much this problem is worth solving for. If the work threatens to
     exceed it, the scope gets cut — the appetite doesn't get raised. One XS–XL scale everywhere, so
     there's only ever one number to reconcile. -->

## Solution sketch

[REQUIRED. The shape of the fix at fat-marker level — 2–5 bullets or a short paragraph. Not a design,
not a plan. Enough that someone can disagree with the approach, not so much that it pre-empts the
plan.]

**Lands on** — Infrastructure: [new service, dependency, job, environment — or none] · Data: [schema,
migration, retention, new fields — or none] · Prompts: [what we say to a model, and where — or none]
· UX: [what a person sees or does differently — or none]

**Downstream impact** — [who else has to change or degrade because of this: another tool that reads
the same data, a route others call, a config key, an export. "None" if nothing.]

<!-- The two lines are different questions. "Lands on" is where the change happens. "Downstream
     impact" is who else feels it. Writing "none" is informative — it's often the most useful thing
     on the line, because it tells a reviewer what they don't have to check.

     A guarantee you're promising NOT to break is neither of these — it belongs in No-gos.

     An image (screenshot, sketch, .pen export, prototype URL) is welcome and makes this section much
     stronger, but it is NOT required. If the work changes a visual surface and the design isn't
     settled, that's a **Design** entry in Feedback needed below — the sketch still gets written, it
     just says what we're going to decide rather than what we decided.

     CAN'T WRITE THIS SECTION? Then the issue isn't ready. Say so rather than guessing — an
     under-defined issue is a legitimate thing to file, but it should announce itself. -->

## Rabbit holes

[The parts that look small and aren't — where someone could disappear for two days. Terse bullets;
omit the heading if there are genuinely none.]

## Considered and eliminated

[REQUIRED. What else was on the table, and why it isn't the plan. One line each.

This is the section that makes an issue arguable: it gives a reader somewhere to push ("you
considered Y — here's why I still prefer it") instead of reopening the whole thing in the comments.
If you're leaving it out because nothing was considered, that's a signal the problem hasn't been
thought through yet, not a reason to skip the section.]

- **[The option]** — [why not]

## Devil's advocate

[REQUIRED. The honest case against doing this. At minimum one of:
  - why this might not be worth doing at all
  - the cheaper, simpler thing that might get most of the value
  - what has to be true for this to be worth it — and whether we actually know it

Write it as if someone who disagrees is reading. If the counter-case is weak, that's fine — say so in
a line. If it's strong, that's the most valuable thing in the issue.]

## No-gos

[Explicitly out of scope, so nobody has to ask and nobody quietly adds it. This is also where a
guarantee you're promising not to break lives — "not changing what we record about consent or when
the server checks it". Terse bullets; omit the heading entirely if none.]

## What done looks like

- [ ] Given \<starting context>, when \<someone does this>, then \<this is observably true>
- [ ] Given …

<!-- Each one checkable from the outside by someone who didn't build it. If a criterion can only be
     verified by reading code, it's written wrong. For a chore, prefer "the setup doc runs top to
     bottom on a clean machine" over "the code is cleaner". Quoted verbatim into the plan and again
     into the PR's test checklist, so worth getting right here. -->

## Feedback needed

<!-- OPTIONAL — include ONLY when this change carries a decision the team should weigh in on BEFORE
     code: Design, Architecture, Schema, or Prompt (see processes/feedback-before-code.md). MOST
     ISSUES DELETE THIS WHOLE SECTION. A PR is too late for feedback, so this says where the
     conversation is happening instead. One bullet-group per area that applies.

     NEVER name a person here, and never @-mention one. "How I'm getting feedback" is the author's
     own answer — a channel, a meeting, a walkthrough, whoever they choose to send it to. Nothing
     in the pipeline reads this to notify anybody; sharing is a deliberate human act. -->

- **Area:** Design | Architecture | Schema | Prompt — [what's being decided, in one line]
- **How I'm getting feedback:** [the author's own plan — where the conversation happens]
- **Sub-issue:** #\<n> [the feedback sub-issue carrying the artifact — or "not opened yet"]

## Context

[OPTIONAL. Links, related issues, prior art, logs, the conversation this came from. For a bug:
suspected cause, when it started, the commit or release that may have introduced it — label guesses
as guesses. Omit if none.]
