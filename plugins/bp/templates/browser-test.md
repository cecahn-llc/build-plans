<!-- The browser-test evidence report for one branch.

     Written by the browser pass (processes/browser-test.md) — normally as the browser leg of /bp:review, which runs it in parallel
     with the diff review — to <worktree>/tmp/browser-tests/<branch>.md (gitignored, per-worktree),
     with the screenshots beside it under tmp/browser-tests/<branch>/ and uploaded to R2.

     It is the durable Browser-test signal: stage.sh reads `tested_sha` for freshness (exactly like a
     review doc's reviewed_sha), and /bp:pr reads the per-criterion rows — criterion, outcome, URL — to
     publish the evidence into the PR body without re-uploading anything.

     Every frontmatter key is functional — keep `tested_sha` exact. Start at the frontmatter. -->
---
branch: <branch>
issue: <issue number or n/a>
tested_sha: <full HEAD SHA this evidence is claimed to cover>
evidence_sha: <full SHA the screenshots were actually shot at — same as tested_sha unless /bp:review
               re-stamped after a comment-only auto-fix; see the note below>
tested_at: <YYYY-MM-DD>
base_url: <the URL the app was driven at, e.g. http://localhost:3000>
auth: <off | saved-session | test-user:<who> | none>
screenshots: <r2 | local | none>
---
# Browser test — <branch>

## Verdict

[one line: `N/M criteria covered, K not covered` — or `no web surface` if the repo had none.]

## Criteria

Every acceptance criterion from the issue, verbatim, with its outcome, the screenshot proving it, and
the public URL that screenshot lives at. A criterion is only `covered` when a screenshot shows it
true — never inferred.

| # | Criterion (verbatim) | Outcome | Screenshot | URL |
|---|---|---|---|---|
| 1 | <AC 1 quoted from the issue> | ✅ covered | `tmp/browser-tests/<branch>/1-<slug>.png` | <public R2 url> |
| 2 | <AC 2> | ⛔ not covered — <reason: login wall / external service / couldn't reach deterministically> | — | — |

<!-- "not covered" MUST carry a reason and MUST NOT have a screenshot. Never mark a criterion
     covered without a shot, and never silently drop one — every AC in the issue gets a row.

     With `screenshots: none` the Screenshot cell is `snapshot: <what browser_snapshot showed>` and
     URL is `—`.

     URL is the R2 public URL minted at capture time (processes/browser-test.md Step 4.5). Leave it `—` when
     `screenshots: local` (R2 not configured, no upload path, or a deliberately-withheld sensitive
     shot) — /bp:pr then falls back to naming the local path rather than embedding a dead image. -->

## Notes

[Anything a reader needs: which flow each screenshot walked, a saved session that was/wasn't found,
 waits that were flaky, criteria deferred and why. Follow-ups worth an issue.

 If `evidence_sha` differs from `tested_sha`, SAY WHY HERE — name the auto-fix commit and what it
 touched. That gap is only legitimate when /bp:review's auto-fixes hit nothing the UI renders (comments,
 tests, non-runtime files); anything touching rendered code means the criteria were re-driven and both
 SHAs moved together, or `tested_sha` stayed put and /bp:pr warns. Never launder a stale stamp.]
