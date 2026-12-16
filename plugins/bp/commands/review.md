---
description: The Review stage — commits pending work, then runs the diff review and the browser pass concurrently against the same commit, classifies every finding by the product's quality policy (fix / defer to the plan's ledger / escalate a class with no row) and, on a plan branch, records every finding it doesn't fix in the plan's ledger, gives every acceptance criterion a verdict with a receipt, compiles one verdict, auto-fixes the minor and obvious findings, persists both durable signals (tmp/reviews/ + tmp/browser-tests/, screenshots on R2) so /bp:pr and /bp:commit can gate on them, and reports in the session — under a plan run, the builder is asked to test in the sprint's own thread as the browser pass starts. Execution-plane — run inside the repo/worktree, target-aware so it can be driven from the hub.
argument-hint: "[project] [low|medium|high|max|ultra] [--base <ref>] [--no-browser] [--no-fix] [--fix-all] [--comment]"
allowed-tools: Bash, Read, Grep, Glob, Write, Edit, Task, Agent, ToolSearch, AskUserQuestion, mcp__docs__read_doc, mcp__docs__write_doc, mcp__docs__list_tree
---

`/bp:review` is the **Review stage** of `${CLAUDE_PLUGIN_ROOT}/processes/issue-pipeline.md`, and it is now the *whole* pre-PR
check: it runs **two legs concurrently** against the same commit and compiles them into one verdict.

| Leg | What it is | Answers |
|---|---|---|
| **Diff review** | the built-in `/code-review` — the adversarial diff engine | *is the code right?* |
| **Browser pass** | the browser-test procedure (`${CLAUDE_PLUGIN_ROOT}/processes/browser-test.md`), driven by a subagent | *does it actually do what the issue asked?* |

Neither answers the other's question, and running them in series meant the second one usually didn't
happen — so they run **at the same time**, on the same SHA, and land in one report. `/bp:review` does not
reimplement either engine; it orchestrates them, **fixes what's obviously broken**, and **persists the
results** as durable signals: `tmp/reviews/<branch>.md` (whose `reviewed_sha` tells `/bp:pr` and `/bp:commit`
whether the current diff has been reviewed) and `tmp/browser-tests/<branch>.md` (whose `tested_sha`
does the same for the evidence, and which carries **public R2 URLs** when screenshots are set to `r2`, so `/bp:pr` can embed the
screenshots without re-uploading anything).

**When the product has a quality policy, the review applies it.** Every finding is classified against
the policy's finding-class table before anything is reported — fixed, deferred to the plan's ledger,
or escalated — and only a *class* with no row reaches you. On a plan branch, nothing it leaves unfixed
lives only in `tmp/`: every such finding is a row in the plan's ledger. The contract is
`${CLAUDE_PLUGIN_ROOT}/processes/review-by-policy.md`; this command references it the way it references `browser-test.md`
and does not restate it.

`/bp:review` **commits any uncommitted work first**, so the normal `/bp:issue-start → /bp:review → /bp:pr` path
needs no separate `/bp:commit` and nothing you've changed is left out of either leg.

`/bp:review` invokes the browser-test procedure rather than duplicating it, so there is one copy of how
a browser pass is run.

## Step 0 — Resolve the work tree, target, and pipeline position

`review` acts on the **current git work tree** (like `/bp:commit` and `/bp:pr`). Resolve `WORKDIR` + the
target, then read the stage:

```bash
SCRIPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/scripts"; eval "$("$SCRIPTS/config.sh")"
# Parse effort + flags without relying on $ARGUMENTS word-splitting
# (bash splits unquoted $ARGUMENTS, zsh does not) so this is portable.
EFFORT="high"; FLAGS=""; BROWSER=1; AUTOFIX=1; FIXALL=0; BASE_REF=""
case " $ARGUMENTS " in
  *" --base="*) BASE_REF="$(printf '%s' "$ARGUMENTS" | sed -nE 's/.*--base=([^[:space:]]+).*/\1/p')" ;;
  *" --base "*) BASE_REF="$(printf '%s' "$ARGUMENTS" | sed -nE 's/.*--base[[:space:]]+([^[:space:]]+).*/\1/p')" ;;
esac
# A --base with no ref (last token, or followed by another flag) must not silently review the wrong range.
case " $ARGUMENTS " in *" --base"*) case "$BASE_REF" in ""|-*) echo "--base needs a ref: --base origin/<branch>"; exit 2 ;; esac ;; esac
case " $ARGUMENTS " in *" --comment "*)    FLAGS="$FLAGS --comment" ;; esac
case " $ARGUMENTS " in *" --no-browser "*) BROWSER=0 ;; esac
case " $ARGUMENTS " in *" --no-fix "*)     AUTOFIX=0 ;; esac
case " $ARGUMENTS " in *" --fix-all "*|*" --fix "*) FIXALL=1 ;; esac
case " $ARGUMENTS " in
  *" low "*) EFFORT="low" ;; *" medium "*) EFFORT="medium" ;;
  *" high "*) EFFORT="high" ;; *" max "*) EFFORT="max" ;; *" ultra "*) EFFORT="ultra" ;;
esac
ARGS="$(printf '%s' "$ARGUMENTS" | sed -E 's/[[:space:]]*(--base[[:space:]]+[^[:space:]]+|--base=[^[:space:]]+|--no-browser|--fix-all|--no-fix|--comment|--fix|low|medium|high|max|ultra)[[:space:]]*/ /g')"
FIRST="$(printf '%s' "$ARGS" | tr -s '[:blank:]' ' ' | sed 's/^ //' | cut -d' ' -f1)"   # cut, not awk '{print $1}': Claude Code substitutes positional args into $1
if [ -n "$FIRST" ] && "$SCRIPTS/target.sh" --list | grep -qxF "$FIRST"; then
  eval "$("$SCRIPTS/target.sh" "$FIRST")"; WORKDIR="$TARGET_PATH"
elif git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  WORKDIR="$(git rev-parse --show-toplevel)"
  eval "$("$SCRIPTS/target.sh")" 2>/dev/null || true   # best-effort TARGET_* (matches worktrees)
else
  echo "Not inside a repo and no project named."; "$SCRIPTS/target.sh" --list; exit 2
fi
[ -z "${TARGET_REPO:-}" ] && TARGET_REPO="$(git -C "$WORKDIR" remote get-url origin 2>/dev/null | sed -E 's#.*github\.com[:/]##; s#\.git$##')"
# ${BASE_REF:+--base=$BASE_REF} is one word when --base was given and nothing at all when it wasn't
# (both shells drop an empty unquoted expansion) — so stage.sh never sees a --base with no value.
git -C "$WORKDIR" fetch origin --quiet   # stage.sh never fetches; a plan branch pushed elsewhere is invisible until this
unset STAGE_ROUTE_OK STAGE_ROUTE_STOP
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}" ${BASE_REF:+--base=$BASE_REF} --refresh)" 2>/dev/null || true   # STAGE_BRANCH, STAGE_REVIEW_DOC, STAGE_COMMITS, STAGE_BASE, STAGE_PLAN_ID, ...
# The route stop: unknown, missing, or stage.sh died — one message, stage.sh's own. Unset means it never
# ran at all, which is unknown too, never "main". An unregistered repo reports OK (main route).
[ "${STAGE_ROUTE_OK:-0}" = 1 ] || { echo "${STAGE_ROUTE_STOP:-stage.sh did not run — the route is unknown, not main.}"; exit 2; }
echo "branch=$STAGE_BRANCH base=$STAGE_BASE (from $STAGE_BASE_SOURCE) plan=${STAGE_PLAN_ID:-none} commits=$STAGE_COMMITS review_doc=$STAGE_REVIEW_DOC has_review=$STAGE_HAS_REVIEW fresh=$STAGE_REVIEW_FRESH browser=$BROWSER autofix=$AUTOFIX"
```

After this you have `$WORKDIR`, `$TARGET_REPO`, `$EFFORT`, `$FLAGS`, `$BASE_REF`, the leg switches, and
the stage vars — notably `$STAGE_REVIEW_DOC` (`<worktree>/tmp/reviews/<branch>.md`),
`$STAGE_BROWSER_DOC` (`<worktree>/tmp/browser-tests/<branch>.md`), `$STAGE_BRANCH`, and the base:
`$STAGE_BASE` (the ref the branch is measured against — whatever `--base` named; else the plan branch
when the issue carries a `plan-<id>` label; else, for a stacked branch, the base of its open PR; else
`origin/main` — `$STAGE_BASE_SOURCE` says which: `flag · review · plan · pr · main`), `$STAGE_MERGE_BASE`, `$STAGE_PLAN_ID` and
`$STAGE_PLAN_BRANCH`. Every range below is `$STAGE_BASE..HEAD`; never a hardcoded `main`.

- If `$STAGE_REVIEW_DOC` is empty, `stage.sh` couldn't resolve a target or a branch at all — say so and
  stop. (It doesn't depend on a registry doc path, so this should only happen on a detached HEAD or
  outside a repo.)

**Load the policy.** Read the product's quality policy — and, when `$STAGE_PLAN_ID` is set, the plan's
`ledger.md` — exactly as **`${CLAUDE_PLUGIN_ROOT}/processes/review-by-policy.md` §1** says. That doc is the contract
for everything policy-shaped in this command: the classification in Step 4, the fix gate in Step 5, the
ledger in Step 5.5, the counts in Step 7, the report in Step 8 — this command references it and does
not restate it. No policy doc → say so in one line and the policy-shaped parts fall away — except Step 5.5 on a plan
branch, which still writes every unfixed finding to the ledger under `## Unclassified`; both legs and
the acceptance-criteria verdict still run. Service unreachable → say so and stop here, before anything
is committed.

**The flags, in one place:**

| Flag | Effect |
|---|---|
| *(none)* | both legs, auto-fix the minor and obvious findings |
| `--no-browser` | diff review only — skip the browser leg even on a web repo |
| `--no-fix` | report everything, change nothing (the old read-only behaviour) |
| `--fix-all` (`--fix`) | hand *every* finding to `/code-review --fix`, not just the minors |
| `--comment` | passthrough — `/code-review` posts findings as inline PR comments |
| `--base <ref>` (or `--base=<ref>`) | measure the branch against `<ref>` instead of what `stage.sh` resolves (`origin/main`, or the plan branch an issue's `plan-<id>` label names) — the lane case |
| `low…ultra` | `/code-review` effort; default `high` |

The `$STAGE_COMMITS` / freshness checks come *after* the commit step (Step 1.5), since `/bp:review`
commits first and that changes both.

## Step 1 — Commit any uncommitted work first (reuse `/bp:commit`)

Both legs test `HEAD`, so anything still uncommitted wouldn't be covered. Commit it now — **don't stop
and send the user to `/bp:commit`**:

```bash
git -C "$WORKDIR" status --short
```

- If the tree is **clean**, skip straight to Step 1.5.
- If there are pending changes, commit them using the **same smart single-vs-multi logic as `/bp:commit`** —
  apply Steps 1–3 of `${CLAUDE_PLUGIN_ROOT}/commands/commit.md` rather than duplicating them: group by concern, one commit if it's a
  coherent unit, ask before splitting if the changes span distinct concerns, present-tense subject under
  72 chars in the repo's style. **Commit locally only — do not push**
  (the guarded path to the remote is `/bp:pr`). `/bp:commit` remains available standalone.

> **Heads-up — `/bp:review` writes to your tree twice.** It commits your pending work (here), and it
> commits its own auto-fixes (Step 5). If you only want read-only feedback on work-in-progress you
> don't intend to land — debug prints, a scratch edit — run the built-in **`/code-review`** directly,
> or `/bp:review --no-fix` if you still want the browser pass.

## Step 1.5 — Re-read the stage, then the review guards

The commit moved HEAD, so re-read the stage before deciding whether there's anything to review:

```bash
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}" ${BASE_REF:+--base=$BASE_REF} --cache)" 2>/dev/null || true   # HEAD moved → the cache key misses and it recomputes; unmoved → no second query
echo "branch=$STAGE_BRANCH base=$STAGE_BASE merge_base=$STAGE_MERGE_BASE commits=$STAGE_COMMITS has_review=$STAGE_HAS_REVIEW fresh=$STAGE_REVIEW_FRESH"
SHA0="$(git -C "$WORKDIR" rev-parse HEAD)"     # the SHA both legs run against
```

- If `$STAGE_COMMITS` is `0`, there's nothing on `$STAGE_BASE..HEAD` to review even after committing —
  say so and stop.
- If `$STAGE_HAS_REVIEW=1` and `$STAGE_REVIEW_FRESH=1`, a current review already exists for this exact
  diff — tell the user and ask whether to re-review anyway before continuing. (A fresh commit in Step 1
  stales any prior review, so this only fires when nothing was committed.)

Both legs are pinned to **`$SHA0`**. Don't let anything else move HEAD until Step 5.

## Step 2 — Decide the browser leg, and bring the app up *before* fanning out

```bash
eval "$("$SCRIPTS/web-surface.sh" "$WORKDIR")"   # WEB_SURFACE, WEB_REASON, WEB_DEV_CMD
echo "web_surface=$WEB_SURFACE ($WEB_REASON) dev_cmd=${WEB_DEV_CMD:-?}"
```

- **`--no-browser`, or `WEB_SURFACE=0`** → one leg only. On a control-plane / CLI / docs repo this is
  the *expected* outcome: say one line (*"no web surface — diff review only"*) and go to Step 3. Never
  pretend to have tested a UI that doesn't exist.
- **`WEB_SURFACE=1`** → carry on here.

**The main loop starts the dev server, not the subagent.** Two reasons: a subagent's output is never
shown to the user, so a URL it prints is a URL nobody sees; and the server must outlive the agent so
you can keep clicking when the review is done.

Bring the app up with the **project's own run step** — prefer the repo's `/run` skill or its documented
dev command over `$WEB_DEV_CMD`, which is only a guess. **One server, auth OFF**, started in the background —
bound to `0.0.0.0` **only when this machine is reached from another one** — `DEV_BASE_URL` is set
(the environment, `.env` or `.env.local`) or the config names an `ssh_remote_host` — otherwise to `127.0.0.1`. An auth-off app on every interface of a laptop is open to its
whole network:

```bash
HOST=127.0.0.1; eval "$("$SCRIPTS/config.sh" 2>/dev/null)" || true
{ [ -n "${CC_SSH_REMOTE_HOST:-}" ] || [ -n "${DEV_BASE_URL:-}" ] || grep -qs '^DEV_BASE_URL=' "$WORKDIR/.env" "$WORKDIR/.env.local"; } && HOST=0.0.0.0
AUTH_ENABLED=false <dev command> --hostname "$HOST" --port <port>
```

One server, not two: **Next 16 refuses a second dev server from the same directory**, and a second one
would leave you testing different state from the one the evidence came from. Auth-off is what makes an
unattended run possible at all — a real sign-in wall (Google OAuth) isn't automatable, and staging-only
test-login routes answer 404 in dev by design.

**Share the paste-able URL with the user the moment the server is up** — on its own line, before
anything is driven. `DEV_BASE_URL` from the project's `.env` + the port; `localhost` is for Playwright, which runs server-side, not for the user. If you
had to seed a test user, share that login too. This is required, not optional — the user wants to click
around the same build the evidence comes from, *while* the review runs.

## Step 3 — Fan out: both legs at once

This is the point of the command. **Spawn the browser agent in the background first, then immediately
invoke `/code-review` in the main loop** — that ordering is what makes them concurrent; invoking
`/code-review` first and the agent afterwards just runs them in series with extra steps.

**Leg A — the browser pass (background subagent).** One agent, briefed with everything it needs so it
re-derives nothing:

> You are the browser leg of `/bp:review` for **$TARGET_NAME**. Read
> `${CLAUDE_PLUGIN_ROOT}/processes/browser-test.md` and execute **Steps 2, 4, 4.5, and 5** of it exactly —
> skip its Step 0 (resolution), Step 1 (web-surface probe), and Step 3 (launching the app); those are
> already done and their results are below. **4.5 is the R2 upload — don't drop it** (it decides from
> `capabilities.screenshots` whether to run); the URLs it mints are what make the evidence shareable and what `/bp:pr` embeds.
>
> - `CLAUDE_PLUGIN_ROOT=<…>` (so `SCRIPTS="$CLAUDE_PLUGIN_ROOT/scripts"` — its Step 4.5 needs it and you're skipping
>   the step that would have set it) · `WORKDIR=<…>` · `TARGET_REPO=<…>` · `TARGET_NAME=<…>` ·
>   `BRANCH=<…>` · `ISSUE=<…>`
> - `BT_BASE_URL=http://localhost:<port>` — the app is **already running**; do not start a server, do
>   not stop the one that's running.
> - `BT_AUTH=off` (or the test user you seeded) · `SHA=$SHA0`
> - `BT_CALLER=review` — you **do** write `tmp/browser-tests/<branch>.md` and run Step 4.5 exactly as
>   it says. What you skip is the user-facing sign-off: don't re-share the URL, don't announce
>   next steps, don't touch the dev server. The orchestrator reports.
>
> Load the Playwright MCP tools first (they're deferred — one `ToolSearch` call, the select list is in
> browser-test.md's preamble). Return a compact structured summary: per criterion, the verbatim text,
> `covered`/`not covered`, the reason if not, the local path, and the R2 URL if one was minted. Then a
> list of anything you saw that looks like a **bug** — a console error, a 500, a broken layout — that
> the diff review won't catch by reading code. Your final text is the return value; don't address the
> user.

If no Playwright/browser MCP is connected (the agent's `ToolSearch` finds nothing), it reports that and
the browser leg is recorded as **not run** — capturing evidence needs the browser integration; never
fake a pass.

**Leg B — the diff review (main loop).** `/code-review` picks its own range — `@{upstream}...HEAD` when
the branch has an upstream, else `main...HEAD` — and takes a target, never a range, so **`$STAGE_BASE`
does not reach the engine**. Two consequences, both handled here:

- **Its `@{upstream}...HEAD` is the right range only when the upstream *is* the base.** After the first
  `/bp:pr` the upstream is `origin/<branch>` and the range is only what's unpushed; on a never-pushed branch
  it falls back to local `main`, which inside a worktree can be weeks stale (main is checked out in the
  primary, so it can't be fast-forwarded here). So, for the engine's run, **make the upstream the base**
  — then `@{upstream}...HEAD` *is* `$STAGE_BASE...HEAD` on every route, main, plan or `--base` lane —
  and restore it afterwards (local config only; `/bp:pr` re-sets it on push anyway):

  The original upstream is **saved to a file before the swap**, beside the review doc, so a run
  interrupted between here and Step 4 can't leave the sprint tracking its base — a plain `git pull`
  would merge the plan branch straight in. Step 4 restores it from that file, and `/bp:pr` Step 1
  repairs it from the same file when it's still there:

  ```bash
  UPSTREAM="$(git -C "$WORKDIR" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true)"
  UPF="${STAGE_REVIEW_DOC%.md}.upstream"; mkdir -p "$(dirname "$UPF")"
  [ -f "$UPF" ] || printf '%s\n' "${UPSTREAM:-none}" > "$UPF"   # an earlier interrupted run's file holds the TRUE original — keep it
  if git -C "$WORKDIR" rev-parse --verify --quiet "refs/remotes/$STAGE_BASE" >/dev/null 2>&1 \
     || git -C "$WORKDIR" rev-parse --verify --quiet "refs/heads/$STAGE_BASE" >/dev/null 2>&1; then
    git -C "$WORKDIR" branch --set-upstream-to="$STAGE_BASE"; ENGINE_RANGE="$STAGE_BASE...HEAD"
  else   # a SHA from --base: not a branch, so it can't be an upstream — the engine falls back to main...HEAD
    [ -z "$UPSTREAM" ] || git -C "$WORKDIR" branch --unset-upstream; ENGINE_RANGE="main...HEAD (wider than the sprint)"
  fi
  echo "engine_range=$ENGINE_RANGE upstream_was=$(cat "$UPF")"
  ```

Now invoke the built-in **`/code-review $EFFORT $FLAGS`**. Let it do the analysis — it is the engine;
`/bp:review` only compiles and persists.

- **Do not pass `--fix`** unless `$FIXALL=1`. `--fix` applies *every* finding, which is exactly what
  Step 5 exists to avoid — the whole point is that only the minor and obvious ones get applied without
  you looking. When `$FIXALL=1`, pass it and skip Step 5's classification (the user asked for all of it).
- Do **not** re-derive a separate review of your own.

**Under the runner (`CC_UNATTENDED=1`), with no PR open yet (`STAGE_PR_STATE=none`) — the testing ask, now.**
A re-review of an open PR (a sync, a stale review) asks nothing: a clean one goes back to `/bp:pr`. The builder tests while the review runs,
so their findings and the review's are fixed in one round. As soon as the main loop is free
— right after invoking `/code-review` when it forks into the background, otherwise the moment it returns,
with the browser leg still running — ask in the sprint's thread with **AskUserQuestion**: what this sprint
changed in a line or two and what to try, options **Tested, looks right** / **Found problems** (they say what
under *Other*) / **Not yet**, and at the bottom, each on its own line: the paste-able dev URL (`CC_DEV_PORT`
on `DEV_BASE_URL`, or the app's own port) or the plan's preview (`CC_PREVIEW_URL`), any test login, and the
sprint issue's URL. No web surface → the same ask, with the sprint issue alone at the bottom. Write the
answer to `tmp/runs/<sprint issue>.builder-test` — the option, their words, and `sha: $SHA0` — so Step 4 and
Step 8 can read it after a restart. Run by hand, none of this applies.

Then wait for the agent's completion notification before compiling.

## Step 4 — Compile, classify, and judge

You now have code findings and criterion outcomes for the same SHA. First, **put the upstream back**
from the file Step 3 saved — always, whatever happened in between:

```bash
UPF="${STAGE_REVIEW_DOC%.md}.upstream"   # re-eval stage.sh --cache first if this is a fresh shell
if [ -f "$UPF" ]; then
  U="$(cat "$UPF")"
  if [ "$U" = none ]; then git -C "$WORKDIR" branch --unset-upstream 2>/dev/null || true
  else git -C "$WORKDIR" branch --set-upstream-to="$U" || true; fi
  rm -f "$UPF"
fi
```

Only when Step 3 fell back to `main...HEAD` does
the engine's range exceed the sprint's; then keep only the findings whose `file:line` falls inside a hunk
of `git diff -U0 "$STAGE_BASE...HEAD"` and say so in Notes. Then compile — don't just staple:

1. **Cross-reference.** A criterion the browser marked *not covered* next to a finding in the code that
   handles it is one story, not two — say so. A finding in code the browser proved works is lower
   priority than one in code no criterion exercised. **Untested-and-flagged is the top of the list.**
2. **Fold in what only the browser saw** — console errors, 500s, a broken layout. These are real
   findings; they just came from running the thing instead of reading it.
3. **Name the coverage gap.** Which acceptance criteria has *neither* leg established? That sentence is
   usually the most useful line in the report.
4. **Classify every finding** against the policy — `review-by-policy.md` §2. Pre-existing and repeated
   patterns are sorted first; each remaining finding takes one row's disposition (`auto-fix` / `defer` /
   `escalate` / `block`); findings with no row are grouped by class into **one escalation each** (§5),
   never one per instance. No policy → skip this point.
5. **Give every acceptance criterion a verdict** — §3: `verified` with a receipt, `not verified` with
   the reason, or `short` with measured-vs-required. A short criterion is a verdict, never a finding.
6. **Diff the scope** — §3: the issue's criteria against the plan's mapping table and *Not doing* lines
   at `$STAGE_PLAN_DOC`; a criterion with no plan row, or dropped since, is named under the verdict.

## Step 5 — Auto-fix the minor and obvious findings

Skip entirely if `$AUTOFIX=0` (`--no-fix`) or `$FIXALL=1` (`/code-review --fix` already did it).

**With a policy, the candidates are only the findings whose row says `auto-fix`, plus the unmatched
ones** (`review-by-policy.md` §2) — a `defer`, `escalate` or `block` row is never auto-fixed, however
small the change looks. Sort each candidate into **fix it** or **raise it**. A finding is auto-fixable
only when **all five** hold:

1. It's **inside the files this branch's diff already touches**.
2. There is **exactly one obviously-correct form** — no design choice, no naming debate, no "it depends".
3. It's **small** — a handful of lines, one concern.
4. It changes **nothing a user or a caller would notice**: no public API / route / prop / CLI-flag
   signature, no schema or migration, no auth or permission logic, no prompt text, no money or billing
   path, no concurrency or transaction boundary.
5. It needs **no new test** to be trusted.

| Auto-fix | Raise it instead |
|---|---|
| typo in a comment, string, or error message | anything in a migration, schema, or auth/permission path |
| unused import / variable / dead code the diff added | a fix with two defensible forms |
| a stray `console.log` or debug print | anything that needs a new test to be believed |
| a missing `await` | a race condition or transaction-boundary change |
| the wrong variable from a copy-paste | an N+1 whose fix means choosing a query shape |
| a missing null/undefined guard the same function already proves necessary | "should this be extracted?" refactors |
| an off-by-one in a bound | anything user-visible, however small it looks in the diff |
| a missing React `key`, a wrong dependency array entry | anything outside the branch's own diff |
| a name inconsistent with the file's own convention | anything over ~15 lines or spanning concerns |

**When you're unsure, don't fix it.** Ambiguity *is* the signal to leave it — a wrong auto-fix costs far
more than a finding the user reads and dismisses in five seconds. The same goes for volume: if the
"minor" pile is more than a handful of items, that's a review the user should read, not a batch to
apply. Show the list and ask. An `auto-fix` row that fails a condition is raised with the condition
named — *policy: auto-fix; not applied — <condition>* — so the row can be sharpened.

Apply them with `Edit`, then **commit them separately**:

```bash
git -C "$WORKDIR" add -A && git -C "$WORKDIR" commit -F - <<'EOF'
fix: apply review findings

- <finding> → <what changed>, in <file>
- …
EOF
SHA1="$(git -C "$WORKDIR" rev-parse HEAD)"
```

One commit, always separate from the work commit — so a reviewer can see review-driven change on its
own and drop it with a single revert if they disagree.

## Step 5.5 — Write the ledger

**On a plan branch, every finding this review doesn't fix becomes a ledger row** — deferred, escalated
(a new class), raised, every nit (not just the five the report lists), pre-existing, each follow-up
worth an issue, and, with no policy, all of them as unclassified. `review-by-policy.md` §4 is the
contract: which section each kind goes in, the row shapes, and the key, `section · class · file ·
branch` — the line isn't part of it, because an auto-fix shifts it. The report in Step 7 stays the
reader's view; the ledger is the record, and `/bp:build-plan-complete` reconciles it before the plan
closes.

With a plan (`$STAGE_PLAN_ID` set): `read_doc` the plan's `ledger.md` **immediately before** writing,
drop every new row whose key is already in its section (a rerun on the same commit writes nothing),
append the rest under their headings — adding any heading an older ledger lacks — and `write_doc` the
whole body with that token; on `CONFLICT` re-read and re-apply only the new rows, re-checking keys. (`fs`
backend: `Edit` the file.) If Step 6 later reverts a fix, its finding is unfixed after all: write its
row then, the same way. **Without a plan nothing is written to any ledger** — deferrals go under
`## Deferred by policy` in the review doc only, as before, and the rest stay in the report. This is the
one corpus write `/bp:review` makes; nothing else here touches the docs service.

## Step 6 — Prove the fixes didn't break anything

You just edited code without anyone looking. Verify before stamping a doc that says the branch is
reviewed.

**a) Static check.** Run the repo's fastest real check — typecheck, then lint (`npm run typecheck` /
`tsc --noEmit` / `mix compile --warnings-as-errors` / whatever the repo actually has; find it, don't
guess at a script name that doesn't exist). If a fix broke it: **revert that fix**, put it back on the
raise-it list with the error, and re-run. Never leave a red build behind an auto-fix.

**b) Browser evidence.** The fix commit moved HEAD past `$SHA0`, which stales the evidence. Resolve it
honestly — pick by what the fixes actually touched:

| The auto-fixes touched | Do |
|---|---|
| nothing (no fixes applied) | nothing — `tested_sha` is already `HEAD` |
| only comments, tests, or non-runtime files | re-stamp `tested_sha: $SHA1`, and record `evidence_sha: $SHA0` + a Notes line naming the fix commit and why the screenshots still hold |
| runtime code the UI renders | **re-drive the affected criteria** — the dev server is still up and hot-reloaded, so this is cheap — then re-shoot, re-upload, and stamp both `tested_sha` and `evidence_sha` at `$SHA1` |
| runtime code, but re-driving isn't possible | leave `tested_sha: $SHA0` and say so — let `/bp:pr` warn honestly rather than launder a stale stamp |

Re-stamping a SHA you didn't re-test is only acceptable in the second row, and only with
`evidence_sha` recording the SHA the pictures actually came from.

## Step 7 — Persist both docs (the durable signals)

Per-branch working artifacts in the work tree's **gitignored `tmp/`** — never committed, never in a
vault, and never written to the docs service with `write_doc` (Step 5.5's ledger rows went to the
plan's `ledger.md`; the review itself never does). Make sure of that first:

```bash
mkdir -p "$(dirname "$STAGE_REVIEW_DOC")" "$WORKDIR/tmp/browser-tests"
# Probe a concrete file path, not the bare dir: `git check-ignore tmp` reports "not ignored"
# even when a `tmp` / `tmp/` pattern is present, which would append a duplicate rule.
if ! git -C "$WORKDIR" check-ignore -q tmp/reviews/.keep; then
  # Add a leading newline when .gitignore doesn't end in one — appending blind to a file whose
  # last line has no trailing \n fuses the two rules ("node_modules" + "tmp/" -> "node_modulestmp/"),
  # silently breaking the existing rule AND failing to ignore tmp/.
  GI="$WORKDIR/.gitignore"
  [ -s "$GI" ] && [ -n "$(tail -c1 "$GI")" ] && printf '\n' >> "$GI"
  printf 'tmp/\n' >> "$GI"; echo "added tmp/ to .gitignore"
fi
SHA="$(git -C "$WORKDIR" rev-parse HEAD)"   # post-fix HEAD
TODAY="$(date +%F)"
```

**a) The review doc** → `$STAGE_REVIEW_DOC`. Every frontmatter key is functional — `stage.sh` reads
`reviewed_sha` for freshness, so keep it exact; the counts are defined in `review-by-policy.md` §7 and
are written on every run, policy or not:

```markdown
---
branch: <STAGE_BRANCH>
issue: <STAGE_ISSUE or n/a>
reviewed_sha: <SHA>
base: <STAGE_BASE>
base_source: <STAGE_BASE_SOURCE>
base_sha: <STAGE_BASE_SHA — the base's tip when reviewed; a lane's /bp:pr compares it before merging>
base_override: <BASE_REF — ONLY when --base was passed; omit the line otherwise>
merge_base: <STAGE_MERGE_BASE>
range: <STAGE_BASE>...HEAD
engine_range: <ENGINE_RANGE — what /code-review actually diffed; equals range unless Step 3 fell back>
reviewed_at: <TODAY>
effort: <EFFORT>
browser: <covered N/M | not run: reason | skipped>
blocked: <true | false>
policy: <product+plan | product | none>
findings_fixed: <n>
findings_deferred: <n>
findings_raised: <n>
findings_important: <n>
findings_nits: <n>
new_classes: <n>
criteria_total: <n>
criteria_verified: <n>
criteria_short: <n>
---
# Review — <STAGE_BRANCH>

## Verdict
[one line, §3: `blocked — <class>` · `clean` · `<i> Important, <n> Nit, <p> Pre-existing`, then
 ` · <s> short` and ` · scope narrowed: <k>` when they apply. Under it, one `Scope narrowed: …` line
 per narrowed criterion.]

## Acceptance criteria
[the §3 table — every criterion verbatim · verified / not verified / short · the receipt.]

## Needs a policy row
[one §5 escalation per new class, ≤8 lines each — or `none`.]

## Findings
### Important
### Nit
[at most five, then `+<n> nits not listed`]
### Pre-existing
[on $STAGE_BASE before this branch — file an issue, don't fix here.]
[Each with file:line and a one-line fix. Include anything the browser leg surfaced (console errors,
 500s) and anything reverted in Step 6a. "No findings" when all three are empty.]

## Deferred by policy
[with a plan: `<d> deferred, <k> other unfixed rows → <ledger reader URL>`. Without one: the §4
 deferral rows themselves. "None" if nothing was deferred and, with a plan, nothing else went to the ledger.]

## Fixed automatically
[each auto-fix: the finding → what changed → file:line. Commit <SHA1>. "None" if there were none.]

## Coverage
[which acceptance criteria neither leg established, and why. This is the honest gap.]

## Notes
[no quality policy for this product / --comment posted inline / --fix-all applied everything /
 follow-ups worth an issue]
```

**b) The browser-test doc** → `$STAGE_BROWSER_DOC`. **The subagent owns this file** — it already wrote
it from `${CLAUDE_PLUGIN_ROOT}/templates/browser-test.md` in browser-test's Step 5. You **amend**, never recreate:
edit only what Step 6b changed (`tested_sha`, `evidence_sha`, any re-driven rows and their fresh URLs)
and leave every other row exactly as the leg recorded it. Rewriting it from the template here would
discard the criterion outcomes and R2 URLs you didn't gather — and that URL column is precisely what
lets `/bp:pr` embed the evidence without re-uploading.

**a) is a full overwrite; b) is an edit.** For the review doc, the latest review at the latest SHA is
all that matters, so replace any existing one outright.

## Step 8 — Report

**Under the runner** (`CC_UNATTENDED=1`), the sprint's own thread is the only channel
(`${CLAUDE_PLUGIN_ROOT}/processes/unattended-runs.md`):

- **A "Needs a policy row" class** → ask the builder in the thread, with AskUserQuestion: the class, its §5
  options with the one you recommend marked *(Recommended)*, and the sprint issue's URL on its own line at
  the bottom; write the row from the answer (`review-by-policy.md` §5).
- **The builder found problems** (`tmp/runs/<sprint issue>.builder-test`, Step 3's ask) → they're findings of
  this review: fix them with the review's own, commit, and run `/bp:review` again — one round for both.
- **A clean review with a PR already open** → carry on to `/bp:pr`; the builder tested before it was opened.
- **A clean review** (every §7 count clean), no PR yet → the sprint's **testing stop** (Stop B). The builder already
  answered at Step 3:
  - *Tested*, and HEAD is still the `sha:` they tested → `git rev-parse HEAD > tmp/runs/<sprint issue>.tested`,
    then carry on to `/bp:pr`.
  - *Tested*, but commits landed since (the auto-fixes, their own findings fixed) → one short AskUserQuestion:
    the commits since (one line each), **Still good** / **Found problems** / **Not yet**, and the same links at
    the bottom (dev URL or preview, the sprint issue, then up to five screenshot URLs). *Still good* → write
    `.tested` with HEAD and carry on to `/bp:pr`.
  - *Not yet*, or no answer → end your turn **without running `/bp:pr`**; the Stop hook asks once more at
    its `test` stage, then the sprint waits for the builder's word in the thread.
- **Anything else** → carry on to `/bp:pr` as below; it leaves an unclean PR open for the builder.

**Otherwise, report.** Nothing is posted anywhere: the report below, in this session, is where the
result goes (`review-by-policy.md` §8).

Keep the dev server **running** — the user almost always wants to keep clicking. Close only the
Playwright browser, and tell them the PID + port so they can stop it themselves.

- **The Verdict line** from the doc, then `criteria <v>/<t> verified, <s> short` and
  `needs a policy row: <class (n)>, … | none`.
- **What was fixed automatically** — one line each. The user must be able to see what you changed to
  their code without reading a diff. Never let an auto-fix arrive silently.
- **What needs them** — each "Needs a policy row" escalation in its §5 shape, the Important findings,
  the not-verified criteria with reasons, and any scope narrowing. Deferred findings are *not*
  listed — `deferred <d> → ledger` is the whole mention; they live in the ledger now.
- **The screenshots, as links they can actually open**: the R2 public URLs (clickable from their
  laptop, unlike a local path or `localhost`). With screenshots set to `local`, or R2 not configured,
  say so once and give local paths; with `none`, there are no shots — never fail the run over it.
- **Re-share the paste-able dev URL** on its own line, plus any test login.
- Both doc paths, and that the branch is reviewed + tested at `<SHA>`.
- The way forward: **`/bp:pr`** — it will see the current review and the evidence, and embed the
  screenshots into the body from the URLs already in the doc. Note that a new commit re-stales both.
  (Under the runner with a clean review, `/bp:pr` waits for the builder's "tested" on HEAD — the testing stop above.)
