<!--
  Body template for a SPRINT ISSUE (created by /bp:sprint-plan). This is a GitHub issue body,
  not a doc — no frontmatter. The batch is attached to this issue as sub-issues; each
  sub-issue carries its own acceptance criteria.

  This body is the ORDERING and the CROSS-ISSUE DECISIONS — scope, sequence, what conflicts,
  and whether one branch is really the right call. It is NOT an implementation plan. That gets
  written once, by /bp:issue-start on this issue, and posted as a COMMENT. Writing one here means
  writing it twice and reading a stale one later.
-->

## Scope

[One sentence on what this sprint is trying to accomplish.]

**Issues in scope:** [count]
**Issues deferred:** [count]
**Estimated total size:** [sum of sizes]
**Branch:** TBD  <!-- /bp:sprint-plan rewrites this to `<this-issue-number>-<slug>` once the issue exists -->

Start it with `/bp:issue-start [project] <this issue number>` — one branch, one review, one PR for the whole batch.

---

## Issue List (priority order)

Execution order is **this table, top to bottom** — not the numeric order of the sub-issues.

| # | Issue | Size | Depends On | Notes |
|---|-------|------|------------|-------|
| 1 | #[num] — [title] | S | — | |
| 2 | #[num] — [title] | M | #[num] | |
| 3 | #[num] — [title] | XS | — | can run parallel to row 2 |

---

## Cross-Issue Analysis & Single-Branch Risks

What looking *across* the batch surfaced — and the decision to ship them on one branch.

- **Redundancies:** [overlaps merged/dropped, or "none"]
- **Synergies:** [issues sequenced adjacent because they share setup/refactor, or "none"]
- **Conflicts:** [issues touching the same files/components, or "none"]
- **Single-branch risks:** [merge coupling, migration ordering, oversized diff, independent-shipping needs, rollback coupling — or "none"]

**Decision:** [proceed as one branch / split into sub-batches (list them) / dropped issues (which + why)]

---

## Questions & Decisions

All questions surfaced during planning, with answers resolved before execution begins.

### [Issue title or topic]

**Q:** [The question that would have caused Claude to pause]
**A:** [The answer, or explicit decision made]

---

## Deferred Issues

Considered but **not** in this sprint — don't pull these in during execution:

| Issue | Reason deferred |
|-------|-----------------|
| #[num] — [title] | [reason] |

---

## Execution Notes

[Anything Claude should know going in — conventions to follow, things to watch out for, context that applies across multiple issues. Especially any "do this once at the end" reconciliation (a single version bump, one README/doc pass) rather than thrashing shared files per issue.]

---

## Blockers

<!-- Blockers hit during execution are posted as COMMENTS on this issue, not edited in here. -->
