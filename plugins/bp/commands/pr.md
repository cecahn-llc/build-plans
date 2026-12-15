---
description: Create a PR for the current branch, committing pending changes and syncing its base first — main, or the plan branch when the issue is a sprint of a build plan. Execution-plane — normally run inside the repo/worktree, but target-aware so it can be driven from the hub.
argument-hint: "[project]"
allowed-tools: Bash, Read, Grep, Glob, mcp__docs__list_tree, mcp__docs__read_doc, mcp__docs__write_doc
---

## Step 0 — Resolve the work tree (execution-plane: operate where you are)

`pr` acts on the **current git work tree** — the worktree or repo you're in — not necessarily the registry's main-repo path. Resolve a `WORKDIR`:

```bash
SCRIPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/scripts"; eval "$("$SCRIPTS/config.sh")"
FIRST="$(printf '%s' "$ARGUMENTS" | awk '{print $1}')"
if [ -n "$FIRST" ] && "$SCRIPTS/target.sh" --list | grep -qxF "$FIRST"; then
  eval "$("$SCRIPTS/target.sh" "$FIRST")"            # explicit hub target → its main repo
  WORKDIR="$TARGET_PATH"
elif git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  WORKDIR="$(git rev-parse --show-toplevel)"                     # in a repo/worktree → operate HERE
  eval "$("$SCRIPTS/target.sh")" 2>/dev/null || true # best-effort $TARGET_REPO (matches worktrees)
else
  echo "Not inside a repo and no project named."; "$SCRIPTS/target.sh" --list; exit 2
fi
[ -z "${TARGET_REPO:-}" ] && TARGET_REPO="$(git -C "$WORKDIR" remote get-url origin 2>/dev/null | sed -E 's#.*github\.com[:/]##; s#\.git$##')"
```

After this you have `$WORKDIR` (where git acts), `$TARGET_REPO` (for `gh`). All git below uses `git -C "$WORKDIR" ...`; GitHub uses `gh ... -R "$TARGET_REPO"`.

## Current context

The stage helper goes **first**, because it decides what every range below is measured against. `$STAGE_BASE` is `origin/main` — or the plan branch (`origin/<prefix><id>-<slug>`, `plan/` by default) when the branch's issue carries a `plan-<id>` label, i.e. it's a sprint of a build plan whose PR targets the plan branch, not `main`. It's a ref, for ranges; `$STAGE_BASE_BRANCH` is the bare name, for `--base`. Both come from the label, never from git. An unregistered repo leaves them unset, so every use below falls back to `main`.

```bash
git -C "$WORKDIR" fetch origin --quiet
unset STAGE_ROUTE_OK STAGE_ROUTE_STOP
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}" --refresh)" 2>/dev/null || true   # STAGE_BASE / STAGE_BASE_BRANCH / STAGE_PLAN_ID (the route) + STAGE_HAS_REVIEW / STAGE_REVIEW_FRESH (review gate) + STAGE_HAS_BROWSER / STAGE_BROWSER_FRESH (browser-test staleness) — step 1.5
# The route stop: unknown, missing, or stage.sh died — one message, stage.sh's own. Unset = it never ran = unknown.
[ "${STAGE_ROUTE_OK:-0}" = 1 ] || { echo "${STAGE_ROUTE_STOP:-stage.sh did not run — the route is unknown, not main.}"; exit 2; }
BASE="${STAGE_BASE:-origin/main}"
git -C "$WORKDIR" branch --show-current
git -C "$WORKDIR" status --short
git -C "$WORKDIR" log --oneline -5
git -C "$WORKDIR" log "HEAD..$BASE" --oneline || echo "none"
git -C "$WORKDIR" diff "$BASE...HEAD" --stat
echo "base=$BASE base_branch=${STAGE_BASE_BRANCH:-main} plan=${STAGE_PLAN_ID:-none}"
# Every later Bash call is a fresh shell. --refresh wrote this work tree's tmp/stage.env; later steps re-read
# with --cache, which reuses it while the branch and HEAD are unchanged — one GitHub query per fact per command,
# by policy. A step that changes a fact (the PR now exists) re-reads with --refresh.
```

Each Bash call is a fresh shell, so the steps that need `$STAGE_BASE` re-eval `stage.sh --cache` first.

## Your task

Create a Pull Request for the current branch.

### Step 1 — Repair the upstream, then handle uncommitted changes

**First, an upstream an interrupted `/bp:review` left swapped.** `/bp:review` points the branch's upstream at
its base for the review engine and saves the original beside the review doc; a run cut off before its
compile step never put it back, and the branch would then push or pull against the plan branch.
The file is there only when that happened:

```bash
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}" --cache)" 2>/dev/null || true
UPF="${STAGE_REVIEW_DOC%.md}.upstream"
if [ -n "${STAGE_REVIEW_DOC:-}" ] && [ -f "$UPF" ]; then
  U="$(cat "$UPF")"
  if [ "$U" = none ]; then git -C "$WORKDIR" branch --unset-upstream 2>/dev/null || true
  else git -C "$WORKDIR" branch --set-upstream-to="$U" || true; fi
  rm -f "$UPF"; echo "restored the upstream an interrupted /bp:review left swapped (now: $U)"
fi
```

If `git status` shows any pending changes, commit them first (follow the same conventions as `/bp:commit`):
- Stage all relevant changes: `git -C "$WORKDIR" add ...`
- Write a clear, present-tense subject under 72 characters
- Commit via a HEREDOC:
  ```bash
  git -C "$WORKDIR" commit -m "$(cat <<'EOF'
  Subject line here
  EOF
  )"
  ```

The working tree must be clean before step 2.

### Step 1.5 — Review gate

The Review stage of `${CLAUDE_PLUGIN_ROOT}/processes/issue-pipeline.md` gates the PR: ship a *reviewed* diff. If Step 1 just created a commit, re-read the stage first so freshness reflects the real HEAD:

```bash
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}" --cache)" 2>/dev/null || true
```

If the repo isn't registered (`stage.sh` couldn't resolve a target), the `STAGE_*` vars stay unset — skip the gate rather than warn spuriously.

- **`$STAGE_HAS_REVIEW=1` and `$STAGE_REVIEW_BLOCKED=true` — fresh *or stale*, checked before anything else** → the last review's policy **blocked** this branch — a `block` row of the product's quality policy matched (a deleted or weakened test, or whatever else the policy names). This is a **stop, not a warning**: quote the Verdict line of `$STAGE_REVIEW_DOC` (it opens `blocked — <class>`), don't push and don't create the PR, and say that a new `/bp:review` at a new SHA is what clears it. No override prompt — the policy is the user's own rule, written down — and a commit on top doesn't turn the block into the stale warning below: only a new review clears it.
- **`$STAGE_HAS_REVIEW=1` and `$STAGE_REVIEW_FRESH=1`** (and not blocked) → the current diff is reviewed. Before proceeding, read what it raised — the counts are in the doc's frontmatter: `grep -E '^(findings_raised|new_classes|criteria_short):' "$STAGE_REVIEW_DOC"`. **All zero → proceed silently.** Any non-zero → one line and a question, not a block: *"the current review raised 5 findings, 1 class needs a policy row, 4 criteria short — open the PR anyway? [y/N]"*. You read the report when it ran; this is the last place acting on it is cheap, and an open PR is where a finding stops being yours to fix quietly.
- **No review (`$STAGE_HAS_REVIEW=0`) or stale (`$STAGE_REVIEW_FRESH=0`)** → warn and ask before proceeding:
  > ⚠️ No current `/bp:review` covers this diff (review is missing or stale at this SHA). Run `/bp:review` first, or continue anyway? [y/N]

This is a **warning, not a hard block** — the user can override. Record their answer and continue.

**Browser-evidence staleness (only when evidence exists).** If a browser pass produced evidence for this branch but you've committed since, warn — the screenshots no longer match the diff, exactly like a stale review. **Don't nag when there's no run at all** (the browser leg is web-UI-only — most repos never have one):

- **`$STAGE_HAS_BROWSER=1` and `$STAGE_BROWSER_FRESH=0`** → warn and ask:
  > ⚠️ The browser evidence is stale (you've committed since the run). Re-run the browser pass (`/bp:review`) to refresh the screenshots, or continue with the old ones? [y/N]
- **`$STAGE_HAS_BROWSER=0`** (no run) or **`$STAGE_BROWSER_FRESH=1`** (current) → say nothing about staleness.

**`evidence_sha` — check it on the *fresh* branch, not the stale one.** `stage.sh` reads only `tested_sha` (as `$STAGE_BROWSER_SHA`), so a doc `/bp:review` re-stamped after a comment-only auto-fix reports `FRESH=1` — which is the point, and also why a warn-only check would never see it:

```bash
grep -m1 '^evidence_sha:' "$STAGE_BROWSER_DOC" 2>/dev/null | sed 's/^evidence_sha:[[:space:]]*//'
```

If it differs from `tested_sha`, the screenshots are one commit older than the stamp claims, by design — `/bp:review` verified the auto-fix touched nothing the UI renders, and the doc's Notes say what it did touch. **Don't warn; disclose**: one line in the PR's evidence section noting the shots predate the fix commit. Silent is wrong (it's a real gap) and warning is wrong (it's a disclosed, checked one).

### Step 2 — Sync the base into the branch first

This is what prevents conflicts from surfacing *after* the PR is created. The base is `$STAGE_BASE` — `origin/main` on the main route, the plan branch on the plan route:

```bash
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}" --cache)" 2>/dev/null || true
BASE="${STAGE_BASE:-origin/main}"
git -C "$WORKDIR" fetch origin --quiet
git -C "$WORKDIR" log "HEAD..$BASE" --oneline
PRE_MERGE="$(git -C "$WORKDIR" rev-parse HEAD)"   # pre-merge ref, for the migration notice below
```

- If nothing on `$BASE` is missing from this branch, it's already current — skip to step 3.
- Otherwise merge the base in: `git -C "$WORKDIR" merge "$BASE"`

**On a sprint branch this is the plan branch — never `origin/main` directly.** `main` reaches a sprint only through the plan branch (`/bp:issue-start` merges it there), so a direct main merge would put commits into the sprint that the plan branch doesn't have and the PR diff against it would show them as the sprint's own work.

**If the merge is clean** → continue to step 3.

**If the merge brought migrations in, say so — but don't prompt.** `/bp:pr` is publishing a branch, not running the app, so interrupting a push to ask about a database helps nobody:

```bash
"$SCRIPTS/migrations.sh" check "$WORKDIR" "$PRE_MERGE"
```

Exit `10` → one line in the final summary, no question: *"the base brought 2 migrations in; your dev DB needs `npm run db:migrate` before you run this branch again."* Never apply here and never `record` — the apply belongs to `/bp:latest` or the next `/bp:issue-start`, where the user is about to actually run something. Exit `0`/no output → say nothing. Contract: `${CLAUDE_PLUGIN_ROOT}/processes/db-sync.md`.

**If the merge produces conflicts**, attempt to reconcile them, then verify before committing:

1. Resolve each conflict by understanding *both* sides — main's intent and this branch's intent — and combining them so neither side's work is lost.
2. **Don't guess on genuinely ambiguous conflicts** (incompatible semantic decisions with no clear correct merge). Run `git -C "$WORKDIR" merge --abort`, list those files, and hand back to the user for manual resolution.
3. Verify the resolution holds: run the repo's own build/test (e.g. `npm test`, `mix compile`, etc. — whatever this repo uses), plus any tests covering the conflicted files. **Never bypass with `--no-verify`-style shortcuts;** if the build or tests fail, fix the resolution or abort.
4. Show the user the resolved diff and a one-line summary of how each conflict was reconciled, then **ask for confirmation before committing the merge**.
5. Once confirmed, commit with `git -C "$WORKDIR" commit --no-edit` to accept the default merge message.

### Step 3 — Check if a PR already exists

```bash
git -C "$WORKDIR" branch --show-current   # capture as <branch>
gh pr list -R "$TARGET_REPO" --head <branch> --json url,state
```

- If an **open** PR exists, push any new commits (including the step 2 sync merge) with `git -C "$WORKDIR" push -u origin HEAD`, refresh its **review receipt** (Step 7.1 — the body is the live one, read back with `gh pr view <number> --json body --jq .body`), then output its URL and stop — no need to create a new one. On the plan route carry on to Step 7.6 as before.
- If only a **merged** PR exists, note it and proceed to create a new PR.

### Step 4 — Push the branch

```bash
git -C "$WORKDIR" push -u origin HEAD
```

### Step 6 — Identify all issues this PR is for (BEFORE writing the body)

On the main route these auto-close on merge (`Closes #N`). On the plan route — `$STAGE_PLAN_ID` set, `$STAGE_BASE_BRANCH` the plan branch — the same list is gathered the same way, but it goes in the body as `Part of #N` (Step 7): GitHub won't close them on a merge into the plan branch, so the repo's close-on-merge workflow does, the moment it merges, however it was merged (`${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` §7).

- Start with the issue inferred from the branch name (e.g. `593-foo-bar` → #593).
- **Pull in its children — but only the ones a diff can close.** A branch closes the parent *and* every **code** child. It must **never** close a **feedback** child (label `feedback`): those are settled by a human recording a decision, and a PR merge auto-closing an unanswered one is exactly the failure this pipeline exists to prevent (see `${CLAUDE_PLUGIN_ROOT}/processes/feedback-before-code.md`).
  ```bash
  # code children — these go in `Closes`
  gh api "/repos/$TARGET_REPO/issues/<N>/sub_issues" --jq \
    '.[] | select([.labels[]?.name] | index("feedback") | not) | .number' 2>/dev/null
  # feedback children still open — these do NOT, they're reported in Step 8
  gh api "/repos/$TARGET_REPO/issues/<N>/sub_issues" --jq \
    '.[] | select([.labels[]?.name] | index("feedback")) | select(.state=="open") | .number' 2>/dev/null
  ```
- **Re-read the stage first** — each Bash call is a fresh shell, so `$STAGE_BASE` is gone and the `:-origin/main` default would run on the plan route, scanning every earlier sprint's commits: `eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}" --cache)" 2>/dev/null || true`.
- Run `git -C "$WORKDIR" log "${STAGE_BASE:-origin/main}..HEAD" --oneline` and scan commit messages and merge commits for `#N` references — branches that batch multiple issues will have several.
- For each candidate `#N`, confirm it's a real, open issue: `gh issue view N -R "$TARGET_REPO" --json number,state,title`. Skip closed/missing ones — **and skip any carrying the `feedback` label**, however it reached the list (a commit message mentioning it is not consent to close it).
- The final list is what should auto-close on merge.

### Step 6.2 — Gather the demo materials (before writing the body)

The PR's reader is **whoever has to test this** — assume they didn't write the code, didn't read the plan, and may not be an engineer. Their question is *"does this solve the issue, and how do I check?"* Three things answer it, and all three are gathered here:

**a) The Loom — required *when there's something to demo*.** Two conditions, and the gate fires only when **both** hold:

```bash
# 1. Does this repo have a user-visible surface? (registry `demo` field; absent = none)
echo "demo=${TARGET_DEMO:-none}"
```

2. **Is this change user-visible?** There's no label to read — judge it conversationally from the issue body and the diff. A **Design** area in the issue's Feedback needed section is a definite yes. A pure refactor, a dependency bump, an internal script, or a prompt change with no visible surface is a no.

| `$TARGET_DEMO` | Is the change user-visible? | Loom |
|---|---|---|
| `none` | any | **not required** — no user-visible surface exists to film |
| `required` | no — internal work, a dependency bump, a prompt change with nothing to show | **not required** |
| `required` | yes — a screen, a flow, anything a person looks at (always yes for a Design feedback area) | **required** |
| `required` | can't tell | **required** — default to asking; it's one question |

Nothing else about a repo predicts this, which is why it's a per-repo registry field. **If `$TARGET_DEMO` is unset** because the repo isn't registered, treat it as `none` and skip — never gate a repo nobody classified. If the repo *is* registered but has no `demo` field, ask once and write it back to the registry (`$CC_REGISTRY`):

> Should PRs in **$TARGET_NAME** require a demo video? (`required` if it has user-facing screens, `none` for control-plane/docs/tooling repos)

**When the gate doesn't fire, skip straight to (b)** — don't mention the Loom, don't add the Demo heading with an apology in it. A PR that never needed a video shouldn't carry a scar where one would have gone. Screenshots (b) are still welcome whenever the change is visual.

**When it does fire**, ask the user directly:

> 📹 Paste the Loom URL walking through this change — the problem, it working end to end, and anything a tester should poke at.

- **They paste one** → it goes in the body, and the PR is created ready for review.
- **They don't have one yet** → **the PR is created as a draft**, and Step 7.4 will not mark it ready. In the body's Demo section, write the literal line `📹 **Loom:** ⛔ Loom required` **in place of the template's `<url>` placeholder** — Step 7.4 matches on that exact string, so a body left with the raw `<url>` placeholder can never be repaired. Say plainly: *"Created as a draft — reply with the Loom URL and I'll fill it in and mark it ready."* This is a real gate: don't offer to skip it, and don't mark a Loom-less PR ready even if asked to "just open it."

**b) Screenshots — the browser-test evidence first, then anything else visual.**

**Primary source: the browser evidence from `/bp:review`.** If `$STAGE_HAS_BROWSER=1`, a report sits at `$STAGE_BROWSER_DOC` with one row per acceptance criterion: the criterion verbatim, its outcome, the local screenshot path, and — this is the part that matters here — **the public R2 URL the screenshot was already uploaded to**. Publish it into the body so the criteria arrive already proven.

**The upload happened at capture time, so `/bp:pr` normally uploads nothing.** The browser pass (`${CLAUDE_PLUGIN_ROOT}/processes/browser-test.md` Step 4.5) mints the URLs the moment the shots exist; `/bp:pr` just reads and embeds them. That's deliberate — it keeps the evidence shareable hours before the PR, and stops a later session from re-uploading out of a checkout whose screenshots have since been overwritten.

**Each Bash call is a fresh shell**, and Step 0 was several calls ago — so `$SCRIPTS`, `$WORKDIR`, the
`STAGE_*` vars and `$BRANCH` are all gone by now. Re-establish them before reading anything, exactly as
Step 8 does:

```bash
SCRIPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/scripts"; eval "$("$SCRIPTS/config.sh")"
WORKDIR="$(git rev-parse --show-toplevel)"
eval "$("$SCRIPTS/target.sh")" 2>/dev/null || true
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}" --cache)" 2>/dev/null || true
BRANCH="$(git -C "$WORKDIR" branch --show-current)"
grep -m1 '^screenshots:' "$STAGE_BROWSER_DOC" 2>/dev/null   # r2 | local | none
echo "shots=${CC_SCREENSHOTS:-local}"   # this machine's choice (config.sh, evaluated above)
```

- **`screenshots: r2`** → embed directly. One line per criterion in the evidence section: `![<criterion, verbatim>](<url>)` for covered ones, and `⛔ <criterion> — not covered: <reason>` (no image) for the rest. The criteria arrive proven, and the not-covered ones are surfaced honestly, not buried.

  **Read the URL cell per row, not just the doc-level key.** `screenshots: r2` means *the run uploaded*, not *every row has a URL* — a shot of a sensitive flow is deliberately withheld and left as `—`. A row whose URL cell is `—` gets its **local path named, never embedded**: `![criterion](—)` is exactly the dead image this whole path exists to avoid.
- **`screenshots: none`** → no images. One line per criterion: `✅ <criterion> — <snapshot receipt>` or `⛔ <criterion> — not covered: <reason>`.
- **`screenshots: local`, or an older doc with no URL column, and this machine's choice is `local`** → don't upload. List the criteria with their local paths (`tmp/browser-tests/<branch>/…`) so you can drag the shots into the PR yourself.
- **`screenshots: local`, or an older doc with no URL column, and this machine's choice is `r2`** → try the upload yourself, once, with the shared uploader (`$SCRIPTS`, `$WORKDIR`, `$BRANCH` from the block above):

  ```bash
  SHA="$(git -C "$WORKDIR" rev-parse HEAD)"
  "$SCRIPTS/r2-upload.sh" --workdir "$WORKDIR" \
    --prefix "browser-tests/${TARGET_NAME:-repo}/$BRANCH/$SHA" \
    "$WORKDIR/tmp/browser-tests/$BRANCH"/*.png
  # <local-path>\t<public-url> per shot · exit 3 not configured · 4 no upload path · 5 not public
  ```

  Note this stamps the key with *today's* HEAD, not the SHA the screenshots were shot at — unavoidable on the fallback path, and harmless (the key is just an address), but don't read it as a freshness claim. Exit `5` still prints the URLs that did verify, so treat it as partial success: embed those, name the rest locally.

  It reads `R2_ENDPOINT` / `R2_BUCKET` / `R2_PUBLIC_BASE_URL` / `R2_ACCESS_KEY_ID` / `R2_SECRET_ACCESS_KEY` **per-repo** from `$WORKDIR/.env.local` first then `$WORKDIR/.env`, tries `@aws-sdk/client-s3` → `aws` → `wrangler` in that order, and `curl`-verifies each public URL returns `200` before handing it back (a key that uploaded is not necessarily a key Camo can fetch). If it succeeds, write the URLs back into the evidence doc so this only ever happens once.

- **No upload path works** → **degrade gracefully, don't fail:** note it, and list the criteria with their local paths (`tmp/browser-tests/<branch>/…`) so the evidence is at least named. One line: *"R2 not usable in this repo — screenshots are in `tmp/browser-tests/`; set `R2_*` in `.env.local` (and `npm i -D @aws-sdk/client-s3`) to embed them inline."* Never post a body full of dead images.
- Genuinely sensitive flows a URL-holder shouldn't see stay out of the auto-embed (a public URL is viewable by anyone with the link) — the browser pass keeps those local by design; link them or leave them to the Loom.

**Other visual sources** (when there was no browser-test run, or as before/after context): a running dev server, an existing screenshot in the issue, a `.pen` export. If the issue's Design feedback already produced exported screenshots or a `.pen` file, reuse those — the PR should show the built thing against what was designed. These don't need R2 if they're already hosted (e.g. GitHub-attached in the issue); only local files you're embedding fresh go through the R2 path above.

**c) The preview URL.** A tester following "pull the branch and run it" is a tester who won't. Find the real entry point:

```bash
gh pr checks <branch> 2>/dev/null | grep -iE 'vercel|preview|deploy' || true
git -C "$WORKDIR" ls-files -- vercel.json '**/vercel.json' .github/workflows 2>/dev/null | head
```

Use the deploy preview when the repo has one (create the PR first, then read its checks and edit the URL in). Otherwise write the branch name plus the exact commands to run it locally.

### Step 6.5 — Flag new infrastructure or one-way-door decisions (conditional)

Some PRs introduce a foundational or hard-to-reverse choice that a reviewer must scrutinize *first*, not discover buried in the diff. Judge — this is a **prompt/judgment call, not an automated detector** — whether this PR either:

- **introduces new infrastructure**: a new dependency, library, framework, tool, service, or process the codebase didn't use before (e.g. adopting an auth framework, a job queue, a new build tool), or
- **makes a one-way-door decision**: a choice that's costly to reverse later (a persisted data format, a public API shape, a vendor lock-in, a schema migration).

Re-read the stage first (fresh shell — `eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}" --cache)" 2>/dev/null || true`), or the `:-origin/main` default below inspects every earlier sprint's changes on the plan route. Inspect the real signals, don't guess: changed dependency manifests / lockfiles (`package.json`, `mix.exs`, `requirements.txt`, `Gemfile`, `go.mod`, …), new CI config, Dockerfiles, or new top-level tooling in `git -C "$WORKDIR" diff "${STAGE_BASE:-origin/main}...HEAD"`.

- **If neither applies — the common case — omit the section entirely.** Ordinary changes stay light; don't manufacture one.
- **If one applies**, emit the dedicated callout at the **top of the body, above `## Summary`** (just after the `Closes #N` lines), filling each of the four points with one or two terse lines:
  1. **Why it was important to add** — the problem it solves.
  2. **Why existing tools wouldn't work** — what we already had and why it fell short.
  3. **What else was considered and discarded** — alternatives weighed + why rejected.
  4. **A brief history of the technology** — how old it is, who created it, and why it was created.

This is deeper and more prominent than the rest of the body — it exists specifically so an irreversible / infrastructure choice gets read first, which is why the template keeps it above everything.

### Step 7 — Create the PR

**Fill `${CLAUDE_PLUGIN_ROOT}/templates/pr-body.md`** — that file is the format; strip its HTML comments from what you post (the review receipt's markers aren't the template's — Step 7.1 adds them, and they stay). Write it to a scratch file and pass `--body-file`, never `--body` with an inlined heredoc (PR bodies carry backticks, `$`, and fenced blocks that shell quoting mangles).

```bash
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}" --cache)" 2>/dev/null || true
BODY="$(mktemp -t pr-body)"     # write the filled template here, then the review receipt (Step 7.1) into it:
[ "${STAGE_HAS_REVIEW:-0}" = 1 ] && LINE="$("$SCRIPTS/review-receipt.sh" line "$STAGE_REVIEW_DOC")" && "$SCRIPTS/review-receipt.sh" apply "$BODY" "$LINE"
gh pr create -R "$TARGET_REPO" --base "${STAGE_BASE_BRANCH:-main}" --title "..." --body-file "$BODY" [--draft]
```

Pass `--draft` when Step 6.2 didn't get a Loom URL. `--base` is the bare branch name — `main`, or the plan branch on the plan route — which is why `stage.sh` exports it separately from the `origin/…` ref the ranges use.

**Title:** clear and descriptive, parsable without project context — same bar as an issue title.

**The rules that make the body land:**

- **Main route: it MUST start with a `Closes #N` line for *every* issue from Step 6**, one per line, before any other content. GitHub only auto-links with these keywords (`Closes`, `Fixes`, `Resolves`) — bare `#N` mentions in prose do **not** close issues. It MUST end with the footer line.
- **Plan route: it starts with `Part of #N` lines instead** — one per issue from Step 6 — then one line: *Targets `<plan branch>`; these issues are closed when it merges there.* GitHub ignores closing keywords on a PR into a non-default branch — a `Closes` there neither links nor closes — so the close-on-merge workflow reads these lines and closes them on merge (`${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` §7).
- **Write for the tester, not the author.** "What this does" leads with what is now possible or fixed, in the issue's own plain language — not with what was edited. If you find yourself listing files, you're writing the wrong section.
- **Don't re-narrate the plan.** It's already a comment on the issue. Restating it here is the duplication this pipeline exists to remove; link the issue instead.
- **Quote the acceptance criteria verbatim** from the issue into the test checklist, each with *how you'd see it's true*. These are the same strings that appeared in the issue and in the plan's mapping table — the point is that a tester can follow one thread from problem to verification.
- **Everything technical goes in "Notes for reviewers"**, at the bottom, where it doesn't stand between a tester and the demo. The one exception is the Step 6.5 callout, which stays at the top by design.

After creation, verify the closing refs took — **main route only**; on the plan route there are no closing refs to check, so skip this:

```bash
gh pr view <number> -R "$TARGET_REPO" --json closingIssuesReferences -q '.closingIssuesReferences[].number'
```

The output should list every issue from step 6. If any are missing, edit the body to add the missing `Closes #N` lines.

### Step 7.1 — The review receipt

Nothing on GitHub records that a review happened — the review doc is gitignored — so every PR body carries one line that does: the commit the review covered and its counts. `/bp:build-plan-complete` checks every merged sprint PR of a plan for it. **Step 7's block writes it** into the body file before `gh pr create` — in the same shell, which is why it lives there. On every later `/bp:pr` against the same PR (Step 3), refresh it in one block:

```bash
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}" --cache)" 2>/dev/null || true
BODY="$(mktemp -t pr-body)"; gh pr view <number> -R "$TARGET_REPO" --json body --jq .body > "$BODY"
[ "${STAGE_HAS_REVIEW:-0}" = 1 ] && LINE="$("$SCRIPTS/review-receipt.sh" line "$STAGE_REVIEW_DOC")" \
  && "$SCRIPTS/review-receipt.sh" apply "$BODY" "$LINE" && gh pr edit <number> -R "$TARGET_REPO" --body-file "$BODY"   # replaces, never a second
```

- The receipt names `reviewed_sha` — the commit Step 1.5 judged fresh — so a push after the review shows at close-out as a mismatch.
- **No review on record** (`$STAGE_HAS_REVIEW=0`, the user overrode Step 1.5) → write no receipt. Its absence is the record; don't invent one.
- Its markers are HTML comments **you keep** — "strip the template's comments" means the template's guidance, never these.

### Step 7.2 — Fill in the preview URL

If the repo deploys previews, the URL only exists once the PR does. Read it back and patch the body:

```bash
# CheckRun entries expose the URL as .detailsUrl; only legacy StatusContext entries have
# .targetUrl (it's null on every modern check), so match on both or this always returns "".
gh pr view <number> -R "$TARGET_REPO" --json statusCheckRollup \
  --jq '[.statusCheckRollup[] | (.detailsUrl // .targetUrl) | select(. != null and test("vercel|preview|deploy"))] | first // ""'
```

Deploys take a minute — if it's empty, don't block on it. Leave the placeholder, tell the user, and move on; they can paste it, or `/bp:pr` again later will find it.

### Step 7.4 — Resolve the Loom (draft PRs only)

Skip this entirely if Step 6.2's gate didn't fire — those PRs were never drafts.

If the gate fired and produced no Loom, the PR is a draft with `⛔ Loom required` in its Demo section. **Leave it a draft.** Close by naming the one thing that unblocks it:

> Draft PR opened: `<url>`. It stays a draft until the Loom is in — paste the URL and I'll fill it in and mark it ready.

When the user later pastes a URL — possibly in a fresh session, after the scratch file is long gone — read the live body, patch the stub, and mark it ready:

```bash
NEW="$(mktemp -t pr-body)"
LOOM='<the URL the user pasted>'
# Literal substitution — NOT sed. A Loom share URL carries query params, and `&` is special in a
# sed replacement (`?sid=x&t=60` would expand to the matched text mid-URL), which corrupts the URL
# *and* leaves the ⛔ stub in place — so the gate below would pass on a still-broken body.
gh pr view <number> -R "$TARGET_REPO" --json body --jq .body \
  | LOOM="$LOOM" python3 -c 'import os,sys; sys.stdout.write(sys.stdin.read().replace("⛔ Loom required", os.environ["LOOM"]))' > "$NEW"

# Only proceed if the stub is actually gone.
if grep -q '⛔ Loom required' "$NEW"; then
  echo "⚠️ stub not replaced — leaving the PR as a draft"; exit 1
fi
gh pr edit  <number> -R "$TARGET_REPO" --body-file "$NEW"
gh pr ready <number> -R "$TARGET_REPO"
```

**Do not run `gh pr ready` on a PR whose Demo section is still stubbed** — that's the whole gate, which is why the `grep` guard above sits between the edit and the `ready`. If the user asks you to open it anyway, say the PR is ready to go the moment the Loom lands, and leave it draft.

### Step 7.6 — Merge a clean plan-route PR into its plan branch

**Plan route only.** A sprint PR into the plan branch whose review is clean closes its own lane: nobody reads the plan branch but the plan's own completion, and a bad merge there reverts with one commit nobody has built on. **`main` never merges here, whatever the review says** — completion into `main` is always a human's hand.

**One merge per plan at a time, and only against the base the review saw.** Two sprints of a plan can run at once as lanes (`${CLAUDE_PLUGIN_ROOT}/processes/unattended-runs.md` §6). When one merges, the other's clean review was taken against an older plan branch — so the merge goes through `plan-merge.sh`, which holds a per-plan lock, checks the conditions, and compares the plan branch's tip on origin with the `base_sha:` the review recorded:

```bash
OUT="$(cd "$WORKDIR" && "$SCRIPTS/plan-merge.sh" "${TARGET_NAME:-}" <number>)"; RC=$?   # it reads the work tree it runs in
printf '%s\n' "$OUT"      # MERGE_RESULT=merged|base-moved|held, MERGE_REASON=…
```

It merges only when **all** hold:

- the base is the issue's plan branch — never `main`, never a `--base` lane;
- `$STAGE_REVIEW_CLEAN` is `1` — the review at HEAD is fresh, unblocked, and every count is clean: `findings_raised 0`, `new_classes 0`, `criteria_short 0`, `criteria_verified` = `criteria_total`, no `Scope narrowed:` line (`${CLAUDE_PLUGIN_ROOT}/processes/review-by-policy.md` §7);
- the PR isn't a draft — the Loom gate didn't fire, or its Loom is in;
- the plan branch hasn't moved since the review, and no other merge into it is in flight.

By exit code:

- **`0` merged** → nothing to close by hand: the repo's close-on-merge workflow closes the sprint issue and its code sub-issues within a minute (`${CLAUDE_PLUGIN_ROOT}/processes/build-plans.md` §7). The plan's main thread ticks the sprint on its plan when the builder tells it the sprint is done (`/bp:build-plan`).
- **`10` base moved** → another lane merged first. Not a failure: go back to **Step 2** (merge the plan branch in), run **`/bp:review`**, then **`/bp:pr`** again — the PR already exists, so that run lands back here with a review taken against the new plan branch. In a live runner session, do it in this turn; the runner counts it as progress.
- **`2`** → not a registered repo or a usage slip — nothing was merged; say so.
- **`11` held** → leave the PR open, as before, and say the `MERGE_REASON` in one line. A sync in Step 2 that made a merge commit leaves the review stale, so it holds too: `/bp:review`, then `/bp:pr` again.

### Step 8 — Output the PR URL

Output the PR URL, and say in one line whether it's **merged into `$STAGE_BASE_BRANCH`** (Step 7.6), **ready for review** or **a draft awaiting the Loom**. If it's a draft, that's the headline — don't bury it under the URL. If this PR is on the plan route (`$STAGE_PLAN_ID` set), or closes a sprint parent, add one line saying the plan's main thread ticks the sprint once it merges — tell it the sprint is done, or run `/bp:build-plan <id>` there — this command never writes the plan. On the plan route say the merge is into the plan branch by name, and that the close-on-merge workflow closes its issues when it merges — now, if Step 7.6 merged it; otherwise when a person does.

Then re-read the stage (each Bash call is a fresh shell, so the earlier `STAGE_*` vars are gone):

```bash
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}" --cache)" 2>/dev/null || true
echo "feedback_open=${STAGE_FEEDBACK_OPEN:-0} list=${STAGE_FEEDBACK_LIST:-}"
```

**If `$STAGE_FEEDBACK_OPEN` is greater than `0`** — the issue has feedback sub-issues still open (`$STAGE_FEEDBACK_LIST`, per `${CLAUDE_PLUGIN_ROOT}/processes/feedback-before-code.md`) — add one line naming them. Not as a gate; the PR is already open and nothing here blocks it. But a PR is too late to ask, so an unanswered feedback issue at this point means the decision got made in code — worth seeing now rather than discovering at merge. Ask whether it's settled and just needs closing, or whether it genuinely went unanswered.

Say it plainly and move on. **Don't comment on it, don't `@`-mention anyone, don't ask anyone to go look** — the same rule that governs every other stage. When it's `0`, say nothing.
