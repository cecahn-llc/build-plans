# Feedback Before Code

**A PR is too late for feedback.** By the time a diff exists the decision has already been made — the
schema is written, the screen is built, the prompt is rewritten — and everything a reviewer says is
either a rubber stamp or a demand to throw work away. Neither is feedback. Both are expensive.

So the discussion happens **during development, not at the end of it**, and **design comes first**.
This doc is the mechanism: how we notice that a change carries a decision worth the team's eyes, and
where that conversation actually happens.

Most issues need none of this. Most changes are obvious, and asking for feedback on them is a tax.
The ones this doc is about are the few that carry a decision which is **ruinous to reverse once
shipped**.

---

## Two rules that override everything below

1. **Nothing notifies anyone automatically.** No command posts a comment, `@`-mentions a person,
   requests a review, or assigns anyone. Ever. The tooling's job ends at *creating a place where
   feedback can happen* and handing you the link. **You** decide who sees it and when.
2. **We never name a reviewer for you.** No command asks "who signs off" and no template suggests a
   person, a role, or a channel. It asks *how you plan to get feedback* — and takes your answer as
   given. A guessed reviewer is worse than none: it's an interruption addressed to the wrong person
   about work that isn't ready.

These rules exist because we broke both. The pipeline used to post a "vetting status" comment naming
a reviewer at *plan* time — before the artifact existed, pointing at a promise, addressed to whoever
seemed plausible. Every part of that was wrong. Resist re-adding any of it, in any polite form.

---

## The four feedback areas

| Area | It applies when the change… | What reviewers need to see |
|---|---|---|
| **Design** | changes something a person looks at, and it isn't already settled with a picture | screenshots of each state, a Loom walking the flow, or a `.pen` export — the alternatives too, not just the favourite |
| **Architecture** | brings in a new service, provider, or major dependency (a test runner counts as much as a cloud provider) | a diagram of where it sits, what it costs, what it exposes, and the alternatives with the reason each lost |
| **Schema** | changes the data model, a contract, or needs a migration | the shape before and after, what reads it today, and the migration + back-compat story |
| **Prompt** | changes what we say to a model | the current prompt and its current output, the output we want, and the approaches being weighed |

**Over-flagging is the failure mode, not under-flagging.** A copy fix on an existing screen is not a
Design area; a new screen is. A query tweak that doesn't change the shape is not a Schema area; a new
column with a migration is. And if the honest answer is *"we already know exactly what this is — here's
the picture / the shape / the prompt"*, then **that is the artifact, and there is nothing to ask about.**
Attach it to the issue and build.

---

## The vehicle: a feedback sub-issue

When an area genuinely needs the team's input, it gets its **own GitHub issue in the same repo,
attached to the parent as a sub-issue**. Not a comment, not a label, not a prose section promising a
conversation later — a real issue, because an issue is a thing people can open, read, and reply to in
one place, and because **it's a work item**: it gets planned, worked and assigned like
any other, on the parent's single branch.

**Its body is a self-contained review packet.** The test is brutal and simple:

> A teammate opens the link cold, with no context and no other tabs. Can they understand what's being
> decided and say something useful — without going anywhere else?

If the answer is no, the sub-issue isn't ready to share. That means the content lives **in the body**:
the Loom embedded, the screenshots pasted, the diagram inline, the schema written out, the prompt
quoted before and after. Where a fuller record exists — an ADR or a prompt doc in the docs home — it
gets **linked for depth, after the substance is already on the page.** A link is not a review packet.
"Hunting around" is how feedback requests die.

The template is `templates/feedback-issue.md`. It carries five things:

1. **What we're deciding** — one line.
2. **What to look at** — the artifact itself, embedded.
3. **What I'm asking you** — the specific questions. Not "thoughts?" — the two or three things where
   an outside opinion actually changes the outcome.
4. **What I've already ruled out** — so nobody spends their reply re-proposing it.
5. **Status** — whether the content is in and it's ready to look at, or what it's still waiting on.

**It's created when the area is identified, not when the artifact is finished.** Opening it early is
how the team sees a decision coming while it's still cheap to influence. That's only safe because of
point 5: a sub-issue that isn't ready says so, at the top, in its own words. Early is fine; ambiguous
is not.

### Its lifecycle — and why closed is the signal

1. **Opened** when the area is identified. Status says what it's waiting on.
2. **Filled** with the artifact — the Loom, the variants, the diagram, the schema, the prompt. This is
   Phase 0 work on the parent's branch, planned with substeps and done *with* you, not homework handed
   back. Status flips to *ready to look at*.
3. **Shared** by the author, however they said they'd get feedback. Never by a command.
4. **Worked** — the answers come back as comments, and the decision settles.
5. **Closed**, with a last comment saying what was decided. **Closing it is the signal**, exactly like
   a branch or a review doc: `scripts/stage.sh` reports `STAGE_FEEDBACK_OPEN` /
   `STAGE_FEEDBACK_LIST`, and the pipeline commands read it instead of asking you to remember.

**An open feedback sub-issue means a decision this issue depends on is still out for comment.** So
the pipeline nudges: `/bp:issue-start` prompts you to fill them and see them closed before the code steps
start, and `/bp:commit` and `/bp:pr` mention any that are still open. **Once they're all closed, the subject
is finished — no command asks about feedback again, and none goes looking for more.** That's the
point of using the closed state rather than a conversation: it's checkable, it survives a `/clear`,
and it stops the nagging the moment the work is actually done.

**None of it is a hard gate.** Nothing blocks branching, planning, committing, or opening a PR on an
unanswered feedback sub-issue. The commands report; the author decides. What they never do is chase
anyone on your behalf.

---

## Where this shows up in the pipeline

### At `/bp:issue-create` — identify the areas, ask how, offer to open them

The classification is conversational. Read the scope, say which of the four areas it plausibly touches
and why, and then ask the one question that matters: **how do you plan to get feedback on this?**

Take the answer as given. Don't propose a reviewer, don't propose a channel, don't infer either from
the repo. If an area needs to go to the team, **offer** to open a feedback sub-issue for it — and
create nothing without an explicit yes.

What lands in the parent issue's body is a short **Feedback needed** section: the area, how feedback
is being gathered, and a link to the sub-issue if one was opened. It exists so the next person to read
the issue knows which decisions are still open — not as a commitment device.

### At `/bp:issue-start` — the feedback items are worked first, on the same branch

**An issue and its children are one piece of work: one branch, one plan, one PR.** That's how a sprint
has always run, and a feedback-bearing issue is the same shape — the only difference is what a child
produces. A sprint child produces a diff. A feedback child produces an artifact and a decision.

So `/bp:issue-start` doesn't hand you a checklist and step back. It **works the feedback items with you**:
drafting the two design variants, writing the schema out with its migration story, diagramming where
the new service sits and what it costs, pulling a real sample of what the prompt returns today. That's
the hardest thinking in most issues, and it's exactly the part that used to get skipped because the
plan reduced it to a one-line "get design feedback". In the plan it gets real substeps, at the same
grain as a code phase.

Then: you share it, the answers come back, you close it, and the code steps follow from what it
settled.

**The park point is named, not hidden.** Every feedback item has a step in the middle that runs at
human speed — once it's shared, the answers arrive whenever they arrive. The plan says so, says
whether the code waits (usually yes, that's the point), and names any step genuinely independent of
the decision if you want to start there. **This is the one thing a sprint batch doesn't have**, and a
plan that pretends it flows straight through is lying about the schedule.

Planning also re-asks the question against the *real* scope, which is sharper than it was at create
time. An area that surfaces now gets the same treatment: name it, ask how, offer the sub-issue.

### At `/bp:pr` — a merge must never close a feedback item

A code child is closed by the PR that implements it. **A feedback child never is.** It's settled by a
human recording what was decided, so it stays out of the `Closes #n` list no matter how it reached
the candidate set — a commit message mentioning it is not consent to close it. Auto-closing an
unanswered feedback issue at merge would be this pipeline's exact failure mode wearing a green badge.

### At `/bp:sprint-plan` — per issue, never on the parent

Feedback areas attach to the **individual issue**, exactly as above. A sprint that bundles a
schema-changing issue carries that issue's feedback sub-issue; the sprint plan sequences it ahead of
that issue's code. Surfacing an unresolved area mid-sprint is exactly the failure this prevents — say
it during planning, or defer that issue out of the batch until the decision is ready.

If one is still open and unanswered when the PR goes up, that's worth a line in the summary — not as
a block, but because it means the process didn't work this time and it's worth knowing why. A PR is
where we find out whether feedback happened, never where we ask for it.

---

## Why this exists

Design and prompt changes fail the same way: **the implementation makes the decision by default, and
leaves no record of what else was considered.** The old item lifecycle called the cure "design
twice, build once"; this is the lightweight version of it — a picture and a real conversation, not a
second pipeline.

- **Design** — code is the most expensive place to decide what something should look like, and the
  hardest place to argue with it.
- **Prompt** — a prompt change looks like a one-line diff and behaves like a system rewrite. Once
  merged, nobody can reconstruct what it used to say, what was tried, or which regression it caused.
- **Schema** and **Architecture** — the same logic applied to the two decisions that are worst to
  reverse once shipped: the shape of the data, and what the system is built on.

The sub-issue is the record that the conversation happened while it was still cheap. That record is
the whole point — not the ceremony of having asked.
