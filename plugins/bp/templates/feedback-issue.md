<!-- The body of a FEEDBACK SUB-ISSUE — one per feedback area (Design / Architecture / Schema /
     Prompt) that needs the team's input before code. See processes/feedback-before-code.md.

     Attached to the parent issue as a sub-issue. Title it "<Area> feedback: <what's being decided>"
     — e.g. "Design feedback: the run-history screen", "Schema feedback: multi-tenant org ownership".

     THE TEST THIS BODY HAS TO PASS: a teammate opens this link cold, with no context and no other
     tabs open. Can they understand what's being decided and say something useful, right here?
     If they'd have to go hunting, it isn't ready to share.

     So the content goes IN THIS BODY: Loom embedded, screenshots pasted, diagram inline, schema
     written out, prompt quoted. A fuller record (an ADR or prompt doc in the docs home) is LINKED
     FOR DEPTH, after the substance is already on the page. A link is not a review packet.

     NEVER @-mention anyone, assign anyone, or name who should review this. Sharing this issue is a
     human act, done deliberately, by the author. -->

**Parent:** #\<n> · **Area:** Design | Architecture | Schema | Prompt

## Status

\<one of:>
- **Ready to look at** — everything below is filled in.
- **Not ready yet** — waiting on \<the Loom / the diagram / the second design variant>. Opened early
  so you can see the decision coming; I'll say here when it's ready.

<!-- REQUIRED, and it goes FIRST. This sub-issue gets opened when the area is identified, which is
     often before the artifact exists. That's deliberate — the team sees a decision coming while it's
     still cheap to influence. It's only safe if arriving early is never confusing, and this line is
     what makes it unambiguous. Update it the moment the content lands. -->

## What we're deciding

[One line. The decision, not the task. "Whether org ownership is a column on `projects` or a join
table" — not "add multi-tenancy".]

## What to look at

[REQUIRED once status is ready. The artifact itself, in this body. By area:

  Design       — screenshots of each state (empty, loading, populated, error), a Loom walking the
                 flow, or a .pen export. Show the ALTERNATIVES, not just the favourite: per the
                 guiding principles, at least two genuinely different takes.
  Architecture — a diagram of where the thing sits and what talks to it, what it costs, what it
                 exposes, and what happens if it goes away.
  Schema       — the shape before and after, written out. What reads it today. The migration and
                 the back-compat story.
  Prompt       — the current prompt and a real sample of what it currently returns, the output we
                 want, and the approaches being weighed.

Embed, don't link. If there's an ADR or prompt doc in the docs home, link it AFTER this section as
"full write-up", not instead of it.]

## What I'm asking you

- [ ] [A specific question where an outside opinion actually changes the outcome]
- [ ] […]

<!-- REQUIRED. Not "thoughts?" — that gets you "looks good". Two or three real questions, each one
     something you'd genuinely act on differently depending on the answer. If you can't name one,
     you may not need this sub-issue: attach the artifact to the parent issue and build. -->

## What I've already ruled out

- **[The option]** — [why not]

<!-- REQUIRED when anything was considered. This is what stops three people spending their reply
     re-proposing the thing you rejected on day one. -->

## How this feeds back in

[What happens to the answers: which issue this unblocks, and what you'll do if the feedback changes
the direction. One or two lines.]

<!-- WHEN THE DECISION SETTLES: comment what was decided, then CLOSE THIS ISSUE. Closing is the
     signal the pipeline reads (stage.sh reports it as STAGE_FEEDBACK_OPEN) — it's how /bp:issue-start,
     /bp:commit and /bp:pr know the conversation happened, and it's what stops them asking again. An open
     feedback issue means a decision the parent depends on is still out for comment.

     No sign-off field, no approver, no deadline addressed at a person. The record is the
     conversation plus the closing note. -->
