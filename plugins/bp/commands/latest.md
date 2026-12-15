---
description: Get the work tree you're in current — ff main in the primary checkout, or merge the branch's base (origin/main, or the plan branch when the issue is a sprint of a build plan) into the branch when you're in a worktree — then catch the dev database up with any migrations that came with it. Refuses on a dirty tree rather than discarding work. Target-aware.
argument-hint: "[project]"
allowed-tools: Bash
---

Get current with `origin/main` **in the space you ran this from**. One command, two shapes — it picks by where you are:

| Where you run it | What it does |
|---|---|
| **Primary checkout** (or `/bp:latest <project>` from the hub) | Switch to `main` and fast-forward it to `origin/main`. The "I finished a branch, get me current for the next piece of work" move. |
| **A linked worktree** | Bring the branch's **base into the branch you're on**, staying on it — `origin/main`, or the plan branch (`origin/<prefix><id>-<slug>`, `plan/` by default) when the branch's issue carries a `plan-<id>` label (a sprint of a build plan). The "main moved under me, catch my feature branch up" move. |

The split isn't arbitrary: `main` can only be checked out in one work tree at a time (normally the primary), so inside a worktree "get latest" can only mean *integrate* main, never *switch to* it. Naming a project explicitly (`/bp:latest my-app`) targets that project's **primary checkout** — from the hub there's no worktree to mean.

**Both shapes then catch the dev database up (Step 3).** git syncs code and nothing else, so a teammate's migration arrives as a file and never reaches your database — "current" is only half true until the migrations run. That half is what silently drifts.

## Step 0 — Resolve the work tree (execution-plane: operate where you are)

Same resolution idiom as `/bp:commit` and `/bp:pr` — a `WORKDIR` that git acts on:

```bash
SCRIPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/scripts"; eval "$("$SCRIPTS/config.sh")"
FIRST="$(printf '%s' "$ARGUMENTS" | awk '{print $1}')"
if [ -n "$FIRST" ] && "$SCRIPTS/target.sh" --list | grep -qxF "$FIRST"; then
  eval "$("$SCRIPTS/target.sh" "$FIRST")"                       # explicit hub target → its primary checkout
  WORKDIR="$TARGET_PATH"
elif git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  WORKDIR="$(git rev-parse --show-toplevel)"                    # in a repo/worktree → operate HERE
  eval "$("$SCRIPTS/target.sh")" 2>/dev/null || true            # best-effort $TARGET_NAME (matches worktrees too)
else
  echo "Not inside a repo and no project named."; "$SCRIPTS/target.sh" --list; exit 2
fi
```

Then decide the mode — a **linked worktree** is one whose `--git-dir` differs from the repo's `--git-common-dir`:

```bash
MAIN="$(git -C "$WORKDIR" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')"
[ -z "$MAIN" ] && MAIN=main          # our repos' convention; falls back if origin/HEAD isn't set
CUR="$(git -C "$WORKDIR" branch --show-current)"
BEFORE="$(git -C "$WORKDIR" rev-parse HEAD)"   # pre-sync ref — Step 4 diffs against it
if [ "$(git -C "$WORKDIR" rev-parse --git-dir)" != "$(git -C "$WORKDIR" rev-parse --git-common-dir)" ]; then
  MODE=worktree
else
  MODE=primary
fi
```

Capture `$BEFORE` **now**, before anything moves — Step 4 needs it to name which migrations this sync brought in, and after the pull it's unrecoverable.

## Step 1 — Refuse on a dirty tree (no surprise stash, no surprise discard)

Both modes need a clean tree — a branch switch and a merge are each unpredictable over uncommitted work. **Refuse; never auto-stash or auto-discard.**

```bash
DIRTY="$(git -C "$WORKDIR" status --porcelain --untracked-files=no)"
```

- **If `$DIRTY` is non-empty:** stop and show `git -C "$WORKDIR" status --short` **plus the actual diff** — the user can't choose what to do with a change they can't see, and editor-generated churn (Peacock rewriting `.vscode/settings.json`, formatter noise) looks identical to real work in a status line. Then hand back both options and let them pick:

  > `$WORKDIR` (on `$CUR`) has uncommitted changes — not touching them. Keep them: `/bp:commit`, or `git -C "$WORKDIR" stash`. Throw them away (only if that diff is editor churn): `git -C "$WORKDIR" checkout -- <path>`. Then re-run `/bp:latest`.

  (Untracked files block neither a checkout nor a merge, so they're allowed — only tracked modifications refuse.)

- **Check the mode's tree, not the other one.** In worktree mode the primary's cleanliness is irrelevant, and vice versa. A stale check against the wrong path is how you end up reporting on a tree you never touched.

## Step 2a — Primary mode: checkout `main` and fast-forward

```bash
if [ "$CUR" != "$MAIN" ]; then
  git -C "$WORKDIR" checkout "$MAIN" \
    || { echo "Couldn't switch $WORKDIR to $MAIN (is it checked out in a worktree?) — resolve that, then re-run. Nothing was pulled."; exit 2; }
fi
git -C "$WORKDIR" pull --ff-only origin "$MAIN"
```

- The pull is **gated on the checkout succeeding** — otherwise it would run against the *current* feature branch and fast-forward the wrong thing.
- **A clean tree before the checkout doesn't mean a clean tree after it.** A file that matched the old branch can differ from `$MAIN`, so the checkout succeeds and the pull then aborts with *"local changes would be overwritten by merge"*. That's not a failure to force past: fall back to Step 1's refusal — show the diff, offer keep-or-discard — and note that the tree is now on `$MAIN` but **not yet advanced**.
- `--ff-only` guarantees no merge commit. If it fails because local `$MAIN` has **diverged** from `origin/$MAIN` (someone committed straight to the primary), don't force it — report it and let the user reconcile (`git -C "$WORKDIR" log origin/$MAIN..$MAIN`).

## Step 2b — Worktree mode: bring the base into this branch

Stay on `$CUR`. Never check out `$MAIN` here. The base comes from the stage helper: `origin/$MAIN` for an ordinary branch, the plan branch for a sprint of a build plan — decided by the issue's `plan-<id>` label, never by git:

```bash
git -C "$WORKDIR" fetch origin --quiet
unset STAGE_ROUTE_OK STAGE_ROUTE_STOP
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}")" 2>/dev/null || true
# The route stop: unknown, missing, or stage.sh died — one message, stage.sh's own. Unset = it never ran = unknown.
[ "${STAGE_ROUTE_OK:-0}" = 1 ] || { echo "${STAGE_ROUTE_STOP:-stage.sh did not run — the route is unknown, not main.}"; exit 2; }
BASE="${STAGE_BASE:-origin/$MAIN}"                          # origin/main, or origin/<prefix><id>-<slug>
git -C "$WORKDIR" log HEAD.."$BASE" --oneline               # what this branch is missing
```

- **Nothing missing** → already current; say so and stop.
- **Otherwise** merge it in: `git -C "$WORKDIR" merge "$BASE"`

**On a sprint branch the base is the plan branch, never `origin/main` directly.** `main` reaches a sprint only through the plan branch (`/bp:issue-start` merges it there before each sprint); a direct main merge would put commits into the sprint that the plan branch doesn't have, and the sprint's PR diff against it would carry them as the sprint's own work. If the plan branch itself is behind main, that's `/bp:issue-start`'s refresh to run, not this command's.

`git merge` fast-forwards on its own when the branch has no commits of its own (fresh from `/bp:worktree-start`), so that case stays a clean fast-forward with no merge commit — don't reach for `--ff-only`, it would just fail on the branches that genuinely need the merge.

**If the merge conflicts**, use the same protocol as `/bp:pr`'s main-sync:

1. Resolve each conflict by understanding *both* sides — main's intent and this branch's intent — so neither side's work is lost.
2. **Don't guess on genuinely ambiguous conflicts.** `git -C "$WORKDIR" merge --abort`, list those files, hand back to the user.
3. Verify the resolution holds — run the repo's own build/test. **Never bypass with `--no-verify`-style shortcuts.**
4. Show the resolved diff and a one-line summary per conflict, then **ask before committing the merge**.
5. Once confirmed: `git -C "$WORKDIR" commit --no-edit`.

## Step 3 — Catch the dev database up (never skip this)

**Getting current means the database too.** git just moved code onto this machine; it moved nothing into the dev DB. Skip this and a teammate's migration sits unapplied — which is the whole reason dev boxes drift for weeks. Full contract: `${CLAUDE_PLUGIN_ROOT}/processes/db-sync.md`.

```bash
"$SCRIPTS/migrations.sh" check "$WORKDIR" "$BEFORE"   # reports only; never touches a database
```

Exit `0` = nothing to do (or the repo has no database — it prints nothing, say nothing). Exit `10` = something to apply. Read the report back in plain language, leading with whichever signal is live:

- **`ARRIVED`** — migrations that landed in *this* sync. Name them and whose work they are, if the log makes that obvious.
- **`UNAPPLIED`** — the real backlog, which is usually **longer** than `ARRIVED`. If it lists files `ARRIVED` doesn't, say so explicitly: *"3 pending, only 1 from this pull — the other 2 have been sitting since last week."* That gap is exactly what's been going unnoticed.
- **`UNAPPLIED: UNKNOWN`** — no recorded apply yet. Don't call it clean and don't guess; say the baseline is unknown and that the runner is idempotent, so applying settles it either way.
- **`BRANCH-ONLY` + `scope=repo`** — these migrations exist only on this branch, and every work tree of this repo shares one dev DB. Say that plainly before asking; applying them changes the schema the primary checkout runs against.
- **`note=`** — surface it verbatim. It's the per-repo gotcha (a repo that deletes old migration files, a runner that needs `--local`).

Then **ask** — never apply on your own initiative:

> `$TARGET_NAME`'s dev DB has 3 unapplied migrations (`0016`, `0017`, `0018`). Apply them now with `npm run db:migrate`? [y/N]

**On yes**, run the `apply=` command from the report, in `$WORKDIR`. Then, **only if it succeeded**:

```bash
"$SCRIPTS/migrations.sh" record "$WORKDIR"
```

- **A failing migration is a real problem — stop and show the error.** Never retry with force flags, never skip the file, never reset the database to make it pass. And never `record` after a failure: a marker over a failed run turns a loud problem into a silent one.
- **If `apply=<none configured>`**, there's no runner wired for this repo. List the pending files, surface the `note` with the manual command, and don't invent one.
- **On no**, that's fine — say it stays pending and `/bp:latest` will raise it again. Don't record anything.

**This step never fails the command.** The git sync in Step 2 already succeeded and stands on its own; a DB probe that errors, times out, or gets declined is reported next to that success, not instead of it.

## Step 4 — Report

```bash
git -C "$WORKDIR" log --oneline -3
git -C "$WORKDIR" status -sb
```

Say plainly **which tree and which branch** you moved, and by how much:

- **Primary mode:** `$WORKDIR` is on `$MAIN` at the latest `origin/$MAIN` — already up to date, or fast-forwarded N commits. If the user ran this from the hub by name, name the path so it's obvious no worktree was touched. They're ready for the next piece of work (`/bp:issue-start`, `/bp:worktree-start`).
- **Worktree mode:** `$CUR` in `$WORKDIR` now contains `$BASE` — **name it** (`origin/main`, or the plan branch, `origin/<prefix><id>-<slug>`) — fast-forwarded N commits, or merged N commits in (say which, and flag the merge commit if one was made). The primary checkout was **not** touched. They're ready to keep working on the branch.

**Always close with where the database stands** — "current" is two things now, and the half that's been going unsaid is the DB. One line: migrations applied, none needed, or *still pending* (say how many, and that they're pending by choice). "Ready for the next piece of work" isn't true with an unmigrated schema, so don't say it while migrations are outstanding.

If the tree ended up somewhere other than what the user asked for — a refusal partway, a mode they didn't expect — say that first, before the git output. Don't report a success shape over a partial result.
