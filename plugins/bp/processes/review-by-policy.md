# Review by Policy

**A finding is only worth a human's time when no rule already answers it.** Once a product has a
quality policy, `/bp:review` classifies every finding against it before anything is reported: what the
policy says to fix is fixed, what it says to defer goes to the plan's ledger — as does everything else
it doesn't fix, on a plan branch — and the only thing that
escalates is a *class* of problem the policy has no row for. Every acceptance criterion gets a verdict
with a receipt, scope that quietly narrowed is named, and the report says what needs you (in a plan run, the builder is asked in the sprint's own thread).

This doc is the contract. `commands/review.md` stays orchestration and references this the way
it references `browser-test.md`: Step 0 loads the policy (§1), Step 4 classifies and judges (§2–3),
Step 5 fixes by disposition (§2), Step 5.5 writes the ledger (§4), Step 7 writes the counts (§7),
Step 8 reports (§8). The policy itself is `templates/quality-policy.md`, instantiated per
product as `quality-policy.md` in its docs home.

**Adherence is by prompt, not machinery.** Some deferrable findings will still reach a
human; the counts in §7 are how we measure that.

---

## 1. Where the policy comes from

Two documents, read in Step 0 right after the stage eval — before anything is committed:

| Document | Where | When |
|---|---|---|
| **Product policy** | `$TARGET_DOCS_PATH/quality-policy.md` | always |
| **Plan-local rules** | `$TARGET_DOCS_PATH/build-plans/<id>-<slug>/ledger.md`, its `## Plan-local rules` table | when `$STAGE_PLAN_ID` is set |

**How to read them** — branch on the backend, never on the URI:

- `TARGET_DOCS_BACKEND=mcp` → `read_doc` in the `mcp__$TARGET_DOCS_SERVER__*` namespace
  (e.g. `mcp__docs__read_doc` — the server's tools must be in `review.md`'s `allowed-tools`; a tool
  the frontmatter omits is blocked silently). Everything
  after `<<<BODY` is the document (`processes/docs-service.md`, "Reading").
- `TARGET_DOCS_BACKEND=fs` → `Read` the file at `$TARGET_DOCS_HOME/quality-policy.md` (and
  `$TARGET_DOCS_HOME/build-plans/<id>-<slug>/ledger.md`).
- `<id>-<slug>` is `$STAGE_PLAN_FOLDER` (the plan branch less its prefix). If `$STAGE_PLAN_ID` is set but the branch is gone,
  `list_tree` `$TARGET_DOCS_PATH/build-plans/` for the `<id>-*` folder; none → treat as no plan.

**Precedence.** A plan-local row with the same `class` as a product row wins *for this branch*; a
plan-local row with a new class extends the table. Both tables have the same columns:
`class | disposition | reason | reverse-by | revisit-trigger`, dispositions
`auto-fix` / `defer` / `escalate` / `block`.

**No policy doc** (the read answers not-found, or the file isn't there) → the review says so in one
line — *"no quality policy for `<product>` — findings reported as before, nothing deferred"* — and
behaves as it did before this doc existed: no classification (§2), no deferrals, no escalations (§5).
On a plan branch its unfixed findings still go to the ledger, under `## Unclassified` (§4).
The acceptance-criteria verdict (§3) and the counts (§7) still run; they need the issue, not the
policy, and `findings_deferred` / `new_classes` are then `0` by construction.

**Service unreachable** (the tool errors rather than answering not-found) → say so and stop, before
Step 1 commits anything. There is no filesystem fallback, and a review that silently skipped the policy
would carry counts that mean nothing (`docs-service.md`, "When the service is unreachable").

---

## 2. The classification pass

Input: **every finding from both legs** — `/code-review`'s findings and anything the browser leg saw
(a console error, a 500, a broken layout). Criterion outcomes are not findings; they go to §3.

**Before matching, two sorts:**

1. **Pre-existing** — the finding sits in code this branch didn't touch (outside the hunks of
   `$STAGE_BASE...HEAD`). It goes to the Pre-existing bucket (§6) whatever the rows say: reported
   once, *file an issue, never fix here*.
2. **Repeated pattern** — the same shape of problem at more than one site is **one finding with a
   count** and the list of sites. It is classified once.

**Then match each finding to one row.** A finding matches a row when its underlying problem is an
instance of the row's `class` — the shape of the problem, not a keyword overlap or the file it sits
in. The more specific row wins; a plan-local row beats a product row of the same class. **Unsure
between a row and no row → no row.** Ambiguity is the signal here exactly as it is for auto-fix: a
human sees the class once, sharpens the row, and the next review matches.

| Disposition | What `/bp:review` does | Counted in |
|---|---|---|
| `auto-fix` | a Step 5 candidate — **still subject to the five-condition test** in `review.md`; the row's `reason` usually names the one correct form. Fails a condition → raised under Findings, prefixed *policy: auto-fix; not applied — \<condition\>*, so the row can be sharpened | `findings_fixed`, else `findings_raised` |
| `defer` | a ledger row (§4), **not a report finding** — the reader never sees it under Findings | `findings_deferred` |
| `escalate` | reported under Findings as **Important**, opening with the row's `reason` | `findings_raised` |
| `block` | reported as Important **and** the Verdict line opens `blocked — <class>`; the review doc's frontmatter carries `blocked: true` so `/bp:pr` sees it without parsing prose, and treats it as a stop, not a warn | `findings_raised` |
| *(no matching row)* | joins a **new class** (below) | `new_classes` |

**No matching row → a new class.** Unmatched findings are grouped by class — the same shape of
problem (*"race in request handlers"*, *"portable-sh idiom"*) — and **each group becomes exactly one
escalation** in the shape of §5. Never one escalation per instance: three races are one class with
three instances. Two exceptions, both applied before grouping:

- An unmatched finding that passes **all five** auto-fix conditions is fixed and counted as fixed. A
  typo is not a policy question.
- A pre-existing finding was already sorted out above.

`--fix-all` short-circuits this: `/code-review --fix` applied everything, so everything it reported
counts as fixed, nothing is deferred, and the classification only labels the report.

---

## 3. The acceptance-criteria verdict

Separate from findings, and above them in the report. **Every** acceptance criterion from the issue —
the `- [ ]` lines under *What done looks like*, verbatim, in order (for a sprint issue, every
sub-issue's, each row prefixed `#n`) — gets exactly one of three words and a receipt:

| Verdict | Means | Receipt (required) |
|---|---|---|
| `verified` | the branch meets it, and here is the proof | the browser-test row's screenshot URL (its local path when `screenshots: local`, its snapshot receipt when `none`); or, for anything a browser can't show, `command · exit code · what it showed` — e.g. `bash -n scripts/stage.sh · 0 · parses`. The review runs the command when it is cheap and deterministic; it never infers |
| `not verified` | no receipt could be produced | the reason: *login wall*, *needs a human (the Loom)*, *external service*, *not attempted on this branch* |
| `short` | attempted and partly met | **what was measured vs what the criterion requires** — *"requires ≤5 nits reported; 7 reported"*, *"4 of 6 rows present"* |

**A short criterion is a verdict, never a finding.** It does not appear under Findings, it is not
classified, and nobody is asked to triage it. The Verdict line counts it, the frontmatter carries it
(`criteria_short`), and the report says it.

```markdown
## Acceptance criteria
| # | Criterion (verbatim) | Verdict | Receipt |
|---|---|---|---|
| 1 | Given …, when …, then … | verified | https://…/1-slug.png |
| 2 | Given …, when …, then … | short | requires ≤5 nits reported; 7 reported |
| 3 | Given …, when …, then … | not verified | needs a human — the Loom |
```

**The Verdict line** — one line, the first thing in the report and the doc:
`blocked — <class>` · `clean` · `<i> Important, <n> Nit, <p> Pre-existing` — then ` · <s> short` when
any criterion is short, and ` · scope narrowed: <k>` when the scope diff found anything. `clean` means
no Important, nothing blocked, nothing short, nothing narrowed.

**The scope diff.** The plan at `$STAGE_PLAN_DOC` (`tmp/plans/<issue>-*.md`) has a section-2 mapping
table — one row per criterion under *How this closes the issue* — and *Not doing* lines under *Risks &
what we're not doing*. Compare the issue's criteria against both:

- a criterion with **no plan row** → the plan never set out to meet it;
- a criterion whose row exists but which a *Not doing* line, or the branch itself (`not verified —
  not attempted`), has **dropped since** → narrowed after planning.

Each is named **under the verdict**, not as a finding: `Scope narrowed: <criterion> — no plan row` /
`— dropped: <the line that says so>`. No plan doc → one line, *"no plan to diff against"*. Narrowing
is not wrong; *unannounced* narrowing is what this exists to catch.

---

## 4. The ledger rows

**On a plan branch, nothing `/bp:review` doesn't fix lives only in `tmp/`.** The review doc is the
reader's view and dies with the branch; the plan's `build-plans/<id>-<slug>/ledger.md` is the record,
and `/bp:build-plan-complete` reconciles it before the plan closes. So every finding the review reports
and doesn't fix becomes a ledger row, in the section for its kind:

| Kind of finding (how it was sorted) | Ledger section | `note` / last column |
|---|---|---|
| `defer` disposition — a promise to revisit | `## Deferred` | `rule applied` · `revisit-trigger` (below) |
| a new class — a "Needs a policy row" escalation (§5) | `## Escalated` | the escalation's proposed disposition, one line |
| `escalate` / `block` disposition, or an `auto-fix` row that failed a condition, or any other Important it didn't fix | `## Raised` | `escalate` · `block` · `auto-fix failed — <condition>` · `important` |
| Nit not fixed — **every one**, not just the five the report lists | `## Nits` | the finding, one line |
| Pre-existing (§2) | `## Pre-existing` | the finding, one line |
| a "follow-up worth an issue" from Notes | `## Follow-ups` | the follow-up, one line |
| any unfixed finding when there's **no policy** (§1) | `## Unclassified` | its severity · the finding |

Fixed findings get no row — the fix commit is their record. A finding is in exactly one section.
**With no policy, every unfixed finding goes to `## Unclassified`** and no other section is used.
With a policy, the table's order is the precedence — a deferred nit is a deferral, an escalated
pre-existing finding is pre-existing — and `## Unclassified` is never used.

**The deferral row** — `## Deferred`:

```markdown
| date | class | instance | rule applied | revisit-trigger |
|---|---|---|---|---|
| 2026-10-22 | concurrency in single-tenant request paths | src/api/jobs.ts:41 @ a1b2c3d, 12-queue | product: defer — one tenant, one writer | multi-tenant |
```

**Every other row** — the same first three columns and a `note`:

```markdown
| date | class | instance | note |
|---|---|---|---|
| 2026-11-06 | zsh word-splitting in command bodies | commands/pr.md:212 @ 9f3e1aa, 135-ledger | `for n in $SUBS` iterates once under zsh |
```

- **date** — the review's `$TODAY`. **class** — the matched row's class verbatim; for an unmatched
  finding, its new class's name (§5); for a finding with no policy, a short name for the shape of
  the problem — the same words the next review would use, because the reconcile groups by it.
  **instance** — `file:line @ sha7, branch` (the header says just `instance`; the branch goes in the
  cell); a repeated pattern is one row with its count and first site
  (`src/api/*.ts ×3, first jobs.ts:41 @ a1b2c3d, 12-queue`). A browser-only finding with no file uses
  the route: `/settings (browser) @ sha7, branch`.
- **Deferred only:** **rule applied** — `product:` or `plan:` plus the row's `reason`;
  **revisit-trigger** — copied from the row.
- **The key is `section · class · file · branch`** — **not the line**. An auto-fix commit shifts line
  numbers, so a line-keyed check re-writes the same finding on every review. The line stays in
  the instance text; it just isn't part of the match. A re-review that finds the same class in the
  same file on the same branch, in the same section, **does not write it again** — on the same commit
  or a later one; the same class in a new file does. A route stands in for the file in a
  browser-only row.
- **A later review never edits or removes a row.** A nit fixed in round two still happened, and the
  reconcile weighs it; outcomes are `/bp:build-plan-complete`'s to write, under `## Reconcile`.

**Writing them (`mcp` backend)** — the compare-and-set protocol of `docs-service.md`, in Step 5.5:

1. `read_doc` the ledger **immediately before** writing — not the copy from Step 0.
2. Drop every new row whose key is already in its section. Append the rest under their sections'
   headings (all in `templates/plan-ledger.md`; add a missing heading, with its table header, at the
   end of the body — an older ledger has only `## Deferred`, and `## Reconcile` stays last when present)
   and `write_doc` the **whole body** with that token.
   `summary: review #<issue> @ <sha7> — <n> rows (<d> deferred, <k> other)`, `issue: <n>`.
   Nothing new → no write.
3. `CONFLICT` → `read_doc` again and **re-apply only the new rows**, re-checking each key against the
   current body (a parallel lane may have written the same row). Never resubmit the previous body
   with the new token.

`fs` backend → `Edit` the file, same rows, same key check. **Without a plan** (`$STAGE_PLAN_ID`
empty) **nothing is written to any ledger** — that path is unchanged: deferrals go under
`## Deferred by policy` in the review doc only, and every other finding stays where the report
already puts it. The product policy row (added when a "Needs a policy row" was answered) is the
durable record of a class. `findings_deferred` counts deferrals either way; the other rows change no
count (§7).

This is the one place `/bp:review` writes to the corpus. The review doc itself stays in `tmp/`.

---

## 5. The escalation shape

One per **new class** — never per instance — under `## Needs a policy row`, **at most eight lines**,
answerable from a phone:

```markdown
**<class>** — <n> instances (<file:line>, <file:line>, …)
Policy gap: no row for this class
Options:
- A. <disposition + rule> — reverse by <a one-line edit / a migration / not reversible>
- B. <…> — reverse by <…>
- C. <…> — reverse by <…>
Recommended default: <A|B|C> — <why, one clause>
Answer: add a row (`class | disposition | reason | reverse-by | revisit-trigger`) or reply "<A|B|C>"
```

- **Group first.** Findings with the same shape of problem are one class. If two escalations would be
  answered by the same row, they are one escalation.
- **Two or three options, never one**, and **each carries its reversal cost** — that is what the human
  is weighing, not whether the finding is real.
- `Policy gap:` names the gap honestly: *no row for this class*, or *rows `<a>` and `<b>` both match
  and disagree* when the table conflicts rather than falls silent.
- **The answer is a row.** Added to the product policy's *Finding classes* table (or the plan ledger's
  `## Plan-local rules` when the class is plan-specific), the class matches on the next run and no
  longer appears. Replying "<option>" **in the session** has the review write that row for you with
  `write_doc`.
- **Under the runner** (`CC_UNATTENDED=1`) the review is running in a live sprint session, so each new
  class is put to the builder **in the sprint's own thread** — an AskUserQuestion with the same options,
  their reversal costs and the default marked *(Recommended)*, the sprint issue's URL on the last line
  (`processes/unattended-runs.md` §4). Their answer is written as the row, exactly as an in-session reply.
  Nothing goes on the issue.
- When nothing is unmatched the section reads `none` — and the report says `needs a policy row: none`.

---

## 6. Severity vocabulary and caps

Three words, as the policy's *Reviewer calibration* section states them. Nothing else — no *critical*,
*major*, *minor*, *suggestion*:

| Word | Means | Cap |
|---|---|---|
| **Important** | breaks behaviour, leaks data, or blocks rollback | none — every one is reported |
| **Nit** | style, naming, a refactor; nothing a user or caller would notice | **at most five reported**; the rest are **counted** in one line: *"+<n> nits not listed"* |
| **Pre-existing** | on `$STAGE_BASE` before this branch | reported once; *file an issue* (or name the open one), never fixed here |

- **A pattern seen more than once is reported once**, with its count and its sites.
- **Every behaviour claim cites `file:line`** — "the handler drops the error" is a claim;
  "`api/jobs.ts:41` drops the error" is a finding.
- The caps apply to what is *reported*; the counts (§7) still see everything.

---

## 7. The counts

Written to the review doc's frontmatter on **every** run — with or without a policy — so a later
roll-up reads numbers, not prose. `reviewed_sha` stays exact; `stage.sh` reads it for freshness.

| Key | Value |
|---|---|
| `base` | `$STAGE_BASE` — the ref the branch is measured against (`origin/main`, or the plan branch, `origin/<prefix><id>-<slug>`) |
| `merge_base` | `$STAGE_MERGE_BASE` — the SHA the range starts at |
| `engine_range` | what `/code-review` actually diffed — `$STAGE_BASE...HEAD`, because `/bp:review` makes the base the branch's upstream for the engine's run; `main...HEAD` only when the base is a bare SHA (a `--base` lane), and then findings are trimmed by hunk |
| `blocked` | `true` when any `block` row matched, else `false` |
| `policy` | `product+plan` when the plan's ledger extended the product policy, `product` when only the product policy applied, `none` when no policy doc existed — so a roll-up can tell a clean policy'd run from one nothing was measured against |
| `findings_fixed` | auto-fixes applied **and kept** after Step 6a (a reverted fix moves to raised) |
| `findings_deferred` | deferral rows written to the ledger's `## Deferred` — or rows under `## Deferred by policy` when there is no plan |
| `findings_raised` | items under `## Findings`: Important + Nit (reported *and* counted) + Pre-existing |
| `findings_important` | of those, the Important ones — what `/bp:pr`'s review receipt calls *blocking* |
| `findings_nits` | of those, the Nits — every one counted, not just the five listed |
| `new_classes` | escalations under `## Needs a policy row` — groups, not instances |
| `criteria_total` | rows in the acceptance-criteria table |
| `criteria_verified` | rows marked `verified` |
| `criteria_short` | rows marked `short` |

`criteria_total − criteria_verified − criteria_short` is the not-verified count; it is not stored.
`findings_raised + new_classes` is *what still reached a human* — the number the plan's checkpoint
tracks.

---

## 8. Where the result goes

Nowhere but the session and the files. `/bp:review` posts no message anywhere: the result is the review
doc (`tmp/reviews/<branch>.md`), the browser-test doc, the report in the session that ran it and, on a
plan branch, the ledger rows. Under the runner the session is the sprint's own thread, so the builder
is asked there (§5; `unattended-runs.md` §2). Who else hears about it is the author's call.

The report opens with the Verdict line, then `criteria <verified>/<total> verified, <short> short ·
needs a policy row: <class (n)>, … | none · fixed <f> · deferred <d> → ledger · raised <r>`, then up to
five screenshot links and, when there is a plan, a link to the ledger — the reader URL your docs
service gives it, or its repo path when docs live in the repo.
