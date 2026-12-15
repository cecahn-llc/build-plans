<!-- The implementation plan for one issue (or one sprint batch).

     Written in FULL to <repo>/tmp/plans/<issue>-<slug>.md, and posted as a COMMENT on the issue
     with sections 1–4 visible and the technical detail folded into <details>.

     Sections 1–4 are what a non-engineer approves. If they can't follow them, the plan isn't
     ready — that is the entire point of this ordering. Do not lead with technical detail, and do
     not let it leak upward: no file paths, no function names, no library names in sections 1–4
     unless the library IS the decision being made.

     No frontmatter — start at the title. -->

# Plan: #\<n> \<issue title>

## In plain terms

[3–5 sentences describing what we're going to do, written for someone who has never seen the
codebase. If you can't explain it this way, you don't understand it well enough to build it yet.]

## How this closes the issue

Every acceptance criterion, mapped to the thing that satisfies it.

| What done looks like | How this plan gets there |
|---|---|
| \<AC 1, quoted verbatim from the issue> | \<one sentence, plain language> |
| \<AC 2> | … |

<!-- If any criterion has no row, say so explicitly and STOP. Either the plan is incomplete, or
     the criterion belongs in a follow-up issue. Silently dropping one is how a PR arrives
     "technically done" with the user's problem still there. -->

## What you'll see change

Concretely, from the outside — this is what gets tested later, and it's what the PR's demo shows.

- **Before:** … → **After:** …
- **Before:** … → **After:** …

[If nothing observable changes — a pure refactor — write "nothing visible changes; this is internal
work" and name what proves it still works.]

## Risks & what we're not doing

- **Risk:** … → *what we'll do if it bites*
- **Not doing:** … *(and why it's out of scope)*

---

<details>
<summary><b>Technical detail</b> — for whoever builds it</summary>

## Approach

[The actual design: components, data flow, the decisions and why they went that way.]

## Steps

<!-- PHASE 0 — the issue's FEEDBACK CHILDREN (Design / Architecture / Schema / Prompt; see
     processes/feedback-before-code.md). They're work items on this same branch, worked FIRST,
     because a PR is too late to ask. One Phase-0 block per feedback sub-issue.

     WRITE THEM AS REAL WORK. Producing the artifact is usually the hardest thinking in the issue —
     give it substeps at the same grain as a code phase. "Draft two layouts and export frames" is a
     step; "get design feedback" is not, and a plan that says that is how this used to get skipped.

     NAME THE PARK POINT. Once it's shared the answers come at human speed. Say so, and say whether
     the code steps wait (usually yes) or which one is genuinely independent. A sprint batch has no
     such pause — this is the one place the plan must admit it isn't a straight run.

     Sharing and closing are the author's acts — the plan says "you share it" / "you close it", never
     names a person, and no step here posts a comment or @-mentions anyone.

     Delete this Phase 0 block when the issue has no feedback children. -->

0. **Phase 0 — #\<sub-issue> \<the decision>:** real work, same grain as a code phase — not "get feedback"
   - a. \<produce the artifact — e.g. "draft two layouts for the run-history screen, export frames"; "write the
     new table out with its migration and back-compat story"; "pull a real sample of what the prompt returns today">
   - b. Fill #\<sub-issue> with it — embedded in the body, plus the specific questions being asked
   - c. **You share it** \<however the issue says feedback is being gathered> — ⏸ **parks here at human speed;**
     \<what happens meanwhile: the steps below wait / step N is independent and can start>
   - d. **Close #\<sub-issue>** with a comment saying what was decided — that's the signal the steps below can start
1. `path/to/file.ts` — what changes and why
2. …

## Tests

[What gets tested, at what level, and what a passing run proves.]

## Docs

[Doc edits this requires.]

</details>
