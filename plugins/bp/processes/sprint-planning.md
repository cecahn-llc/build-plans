# Sprint Planning Process

Sprint planning transforms a set of GitHub issues into a fully ordered, sized, and clarified execution plan. The goal is to front-load all decision-making so that Claude can work through the backlog with minimal interruption.

A sprint plan is complete when every issue in scope is sized, prioritized, dependency-mapped, and has no unresolved questions that would block implementation.

---

## When to run this

- Before starting a batch of related work
- When a milestone or backlog has grown large enough to need ordering
- When you want Claude to execute autonomously across multiple issues

---

## Steps

**1. Pull the issue list**

Collect all issues in scope — from a milestone, label, or explicit list. For each issue, capture:
- Title and URL
- Current description
- Labels and assignees
- Any linked PRs or references

At this stage, do not judge or filter — just inventory.

**2. Enrich each issue**

Review each issue and ensure it is **clear enough to plan later without follow-up questions**. For each one, in this order:

- **Push & pull (at the issue level).** 1-2 sentences each. Where are we now with this surface area? What does done look like *relative to the project's pull* (the product's `roadmap.md` — the objective and key results are the pull, the Now or Next feature row the issue serves is the push; or the `## Push & Pull` of `explorations/<slug>/index.md` while the idea is still exploring)? This is the project-in-ecosystem lens, scoped to the issue. If the issue doesn't visibly move the project toward its pull, it probably doesn't belong in this sprint.
- **Job story — only if there's a real trigger.** *When [situation] I want [action/capability] so that [outcome].* Lead with the **situation**, not a persona; the trigger is the part that gets forgotten and the part that determines the solution. If the user is someone other than an app end user, name the role: *When (as a developer of the app) [situation]…*. **Don't manufacture one** — a reverse-engineered job story is ceremony, and an issue that has no describable trigger is telling you something. One or two per issue at most; more usually means the issue is too broad.
- **Solution sketch.** Required (see `templates/issue.md`): the fat-marker shape of the fix, plus **Lands on** (Infrastructure · Data · Prompts · UX — `none` is a real answer) and **Downstream impact** (who else has to change or degrade). This is what makes the sizing and dependency calls in §3–§4 grounded rather than guessed, so it comes *before* them.
- **Considered and eliminated · Devil's advocate.** Both required. In a sprint they earn their keep twice over: an option rejected on one issue is often the same option someone proposes for its neighbour, and the counter-cases are where "should this be in the batch at all" gets settled.
- **Acceptance criteria.** Given/When/Then, checkable from the outside by someone who didn't build it.
- **Title.** Names the change, in the imperative — not the symptom. Bugs keep their symptom; investigation stays verb-first.
- **Feedback before code.** No labels. If an issue changes the data model, adds a service or major dependency, alters a visual surface not settled with a picture, or changes a model prompt, it needs a **Feedback needed** section in its body — and that feedback wants to happen *before* the sprint, not on the batch's shared PR (see `processes/feedback-before-code.md`).
- **Flag** any issue that's too vague to implement — clarify before the sprint starts, not during.

The order matters: push/pull → story → sketch → criteria. Forces first means the story can't silently absorb a motivation that wasn't actually examined, and the sketch can't be written before anyone has said what the work is *for*.

**Enrichment is not planning.** This step makes each issue *clear*; it does not produce an approach, file-level steps, or affected-component lists. The implementation plan is written **once**, at `/bp:issue-start` on the sprint parent, against the code as it actually is by then. A plan written here is a plan written twice and read stale — see `processes/issue-pipeline.md`.

**3. Size each issue**

Estimate implementation effort using a simple scale:

| Size | Description |
|------|-------------|
| XS | < 30 min — a single clear change |
| S | ~1–2 hrs — a well-scoped feature or fix |
| M | ~half day — moderate complexity, a few moving parts |
| L | ~1 day — significant work, multiple components |
| XL | > 1 day — break this down before the sprint |

If an issue is XL, either break it into smaller issues or explicitly mark it as a multi-session item.

**4. Map dependencies**

For each issue, identify:
- Blocked by: issues that must be done first
- Blocks: issues that cannot start until this one is done
- Related: issues with shared surface area (risk of conflicts)

Mark any issues that can run in parallel.

**5. Cross-issue analysis & single-branch delivery risk**

A sprint is more than a stack of well-formed issues — the batch ships on **one branch and one PR**, so look *across* the issues:

- **Redundancies** — overlapping or duplicate work on the same surface. Merge or drop.
- **Synergies** — shared setup, refactor, or new abstraction. Sequence those issues adjacent so the first pays a cost the rest reuse.
- **Conflicts** — issues touching the same files/components that would collide. They constrain ordering and parallelism.
- **Single-branch delivery risk** — surface, *before committing to the batch*: merge coupling (one risky issue gating the merge of safe ones), migration/schema ordering, a combined diff too large to review well, anything that needs to ship independently (flag-gated or on its own cadence), and rollback coupling. Get an explicit decision — proceed as one branch, split into sub-batches, or drop issues — rather than discovering the hazard mid-execution.

**6. Surface questions**

For each issue, ask: *what could cause Claude to stop and wait for a human?* Common sources:
- Ambiguous requirements ("make it better" without a definition)
- Missing design decisions (which UI pattern? which API shape?) — a *visual* one isn't a question to answer here, it's a **Design feedback area** whose picture and the conversation about it must be settled before the sprint starts
- Unclear error handling or edge cases
- Dependency on external systems or credentials
- Decisions that affect other issues (schema changes, shared components)

Write down every question. Then answer them, or explicitly decide they are out of scope for this sprint. No open questions should remain at the end of planning.

**7. Prioritize**

Order the full issue list for execution. Consider:
- **Dependencies first** — unblocking work goes before blocked work
- **Risk early** — tackle the highest-uncertainty issues at the start of the sprint, not the end
- **Value over comfort** — don't sequence by ease; sequence by impact
- **Parallel opportunities** — group independent issues that could run concurrently

**8. Produce the sprint issue**

The sprint plan is **a GitHub issue, not a document** — there is no sprint doc, no vault folder, no frontmatter. Nothing is written to the docs service: the sprint is one line on its **build plan**, `products/<slug>/build-plans/<file>.md`, which the sprint's planning run records and `/bp:build-plan` ticks — never `/bp:sprint-plan`. Draft the body from `templates/sprint-issue.md`:
- The ordered issue list with sizes and dependency notes (each row referencing `#N`)
- The cross-issue analysis and the single-branch decision from step 5
- Answers to all questions surfaced in step 6
- Any issues deferred out of scope, with rationale
- Execution notes that apply across the batch

Then open it in the target repo and **attach every in-scope issue to it as a sub-issue**. The parent now owns the batch: the plan, the order, and the membership all live in one place GitHub already knows how to render.

---

## Output

- A **sprint issue** in the target repo, labelled `sprint`, with the batch attached as sub-issues
- All in-scope issues enriched with acceptance criteria on GitHub
- No open questions

---

## Approval

**Approval precedes creation.** The drafted body is reviewed by the human, and the sprint issue is only opened once it's approved — so an existing sprint issue *is* an approved sprint, and there's no draft/approved status to track. Once it exists, `/bp:issue-start <sprint-issue#>` works the issue list in priority order without requesting further input unless a true blocker is encountered (something that was not and could not have been anticipated during planning).

If a genuine blocker is hit during execution, Claude pauses, **comments it on the sprint issue**, and surfaces it — rather than making a silent design decision.

## Two modes

- **By hand** — `/bp:sprint-plan <issues>`: every gate above is a question to the user, and nothing is created before an explicit yes.
- **Planning mode** — `/bp:sprint-plan <project> --planning <plan-id> <label>`, run by a build plan's planning run (`processes/unattended-runs.md`): the batch comes from the plan's brief, every gate takes its Recommended answer and is **written into the sprint issue** — the risk gate's call and reason under Cross-Issue Analysis, each decision under Questions & Decisions — and a question with no recommended answer is asked in the run's own thread. Everything filed is held for the run's single approval. The rubric is the same; only who answers the gates changes.
