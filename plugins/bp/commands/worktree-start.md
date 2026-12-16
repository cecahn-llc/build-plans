---
description: Create a git worktree for a PR, issue, or explicit branch in any registered repo, catch its dev database up with any pending migrations, then optionally launch it — `rc` for a tmux Remote Control session, `vscode` for a window, nothing by default. Target-aware — run from the hub against any project, or from inside a repo.
argument-hint: "[project] <issue-or-pr-number> [--pr|--issue] [rc|vscode] | [project] --branch <name> [rc|vscode]"
allowed-tools: Bash, Read, Grep, Glob
---

## Step 0 — Resolve the target repo (every orchestration skill starts here)

The first whitespace-delimited token of `$ARGUMENTS` *may* be a registered project name:

```bash
SCRIPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/scripts"; eval "$("$SCRIPTS/config.sh")"
FIRST="$(printf '%s' "$ARGUMENTS" | awk '{print $1}')"
if "$SCRIPTS/target.sh" --list | grep -qxF "$FIRST"; then
  eval "$("$SCRIPTS/target.sh" "$FIRST")"   # explicit target; rest of $ARGUMENTS is the args
  ARGS="$(printf '%s' "$ARGUMENTS" | cut -s -d' ' -f2-)"
else
  eval "$("$SCRIPTS/target.sh")" || { "$SCRIPTS/target.sh" --list; exit 2; }  # resolve from cwd
  ARGS="$ARGUMENTS"
fi
```

If the resolver exits non-zero (you're in the hub with no project named and cwd isn't a registered repo), show the project list and ask which one. After this step you have `$TARGET_NAME $TARGET_PATH $TARGET_REPO $TARGET_WORKTREE_PARENT $TARGET_SYMLINKS` and `$ARGS` (the number and/or flags, or `--branch <name>`).

`$TARGET_PATH` is always the **main repo** (the registry stores the main repo path), so every worktree op is `git -C "$TARGET_PATH" worktree ...` and every GitHub call is `gh ... -R "$TARGET_REPO"`. You never need to discover the main repo from the worktree list. The new worktree always lives at `"$TARGET_WORKTREE_PARENT/<branch>"`.

## Your Task

Create a git worktree for a PR, issue, or explicit branch — then, if asked, **launch** it. This command only sets up the tree; planning happens separately, in whatever the launch mode gives you.

### Step 1 — Parse the arguments

Two independent things come out of `$ARGS`: **what to check out** and **how (or whether) to launch it**.

**Launch mode — a bare trailing token, default `none`.** Scan `$ARGS` for a standalone word `rc`, `vscode`, or `none` (accept `--rc` / `--vscode` / `--none` too), **strip it out**, and keep the rest as the checkout args. One guard: don't strip a token that is the *value* of `--branch` — `--branch rc` means a branch literally named `rc`.

| Mode | What happens in Step 6 |
|---|---|
| `none` *(default)* | Nothing. The worktree exists; you go there yourself. |
| `vscode` | `code "$WT"` — a new VS Code window, the old behaviour. |
| `rc` | A detached **tmux** session named for the worktree, running `claude --remote-control` inside it. |

**Checkout args** — what's left is either a number (PR/issue) or `--branch <name>`. **Three ways to read it:**
- **Explicit branch (`--branch <name>`)** — use `<name>` verbatim, skip the PR/issue lookup. Useful for misc branches not tied to one issue.
- **PR** — if `$ARGS` contains `--pr` (or the user said "pr"), treat the number as a PR number.
- **Issue** — if `$ARGS` contains `--issue` (or the user said "issue"), treat the number as an issue number.
- Otherwise auto-detect a bare number: try `gh pr view <num> -R "$TARGET_REPO" --json number,headRefName,title` first; if it returns a result it's a PR, otherwise try `gh issue view <num> -R "$TARGET_REPO" --json number,title`. If neither works, ask the user.

### Steps 2–4 — Create the worktree (one script)

Branch naming, `git worktree add`, and the machine-local symlinks are all one helper — the same one a remote spawner can call, so there is a single implementation rather than a prose copy and a script copy that drift:

```bash
OUT="$("$SCRIPTS/worktree-create.sh" [--pr|--issue|--branch NAME] "$TARGET_NAME" [<number>])" || RC=$?
eval "$OUT"    # WT_PATH WT_BRANCH WT_KIND WT_EXISTED WT_SYMLINKED WT_SKIPPED WT_MIG WT_MIG_APPLY
WT="$WT_PATH"
```

Pass the flags through from Step 1; with a bare number and no flag it auto-detects PR first, then issue. What it does:

- **Branch name.** A PR uses its head branch. An issue **reuses an existing branch** matching `refs/heads/<number>-*` (local, then `origin/`) if there is one, and otherwise generates `{number}-{kebab-of-title}` capped at 48 chars. That reuse matters: slugs written by hand here and in `/bp:issue-start` are shortened by judgement (#9 "Add Soft Costs as a separate budget section with per-item margins" → `9-soft-costs-budget-section`), and a mechanical regeneration would put a *second* worktree on a *second* branch for one issue. **If you want a specific shortened name, pass `--branch` yourself** — that is now the way to get one.
- **The tree**, at `$TARGET_WORKTREE_PARENT/<branch>`. A new branch starts off `origin/main` — unless the issue carries a `plan-<id>` label (applied by the build-plan commands when the sprint was filed, never retroactively), in which case it starts off the plan branch (`origin/<prefix><id>-<slug>`, `plan/` by default) so its PR can target that branch. The helper does **not** merge `main` into the plan branch first — that's `/bp:issue-start`'s attended job, and this helper's other caller is an unattended remote chat message that must never push; run `/bp:issue-start` in the worktree and it refreshes the plan branch then. Idempotent: an existing worktree comes back as `WT_EXISTED=1` rather than an error.
- **The symlinks** from `$TARGET_SYMLINKS`, reported as `$WT_SYMLINKED` and `$WT_SKIPPED`.

⚠️ If `node_modules` is among the symlinks it's now **shared** with the main repo — **do not run `npm install` inside the worktree**, as it would mutate the main repo's store. If a branch changes dependencies, install in the main repo (or give that worktree its own install).

**Issue mode — no gate here.** An issue needing feedback before code (Design / Architecture / Schema / Prompt; see `${CLAUDE_PLUGIN_ROOT}/processes/feedback-before-code.md`) is **not** a hard block — it's handled as Phase 0 of the plan inside `/bp:issue-start`, which you run in the worktree after this.

**Exit 2** is bad input (unknown project, a number that is neither PR nor issue, an explicit `--pr` that resolves to no PR, a project with no `worktree_parent`, or an issue labelled `plan-<id>` whose plan branch isn't on origin — stderr names the `/bp:build-plan <project> <id>` to run first; never guess the slug) — nothing was created; report it and stop. **Exit 4** means no usable worktree, and stderr says which of two: the branch is **already checked out somewhere else** — an ordinary situation, so point the user at that tree rather than reporting a failure — or git genuinely failed (including a path that exists but isn't a registered worktree, which the helper refuses to touch).

### Step 5 — Catch the dev database up (never skip this)

A fresh worktree is code the dev database has never seen. If the branch is off `origin/main` (or a plan branch, which carries main plus the plan's earlier sprints), it carries every migration merged since you last applied one; if it's a PR branch, it carries that PR's schema changes too. Nothing about `git worktree add` touches a database. Full contract: `${CLAUDE_PLUGIN_ROOT}/processes/db-sync.md`.

`worktree-create.sh` already ran the probe — `$WT_MIG` is `none` (no database), `clean`, `pending`, or **`unknown`** (the probe itself failed — treat that as *ask*, never as clean; a failed probe read as nothing-to-do is exactly the silent drift `${CLAUDE_PLUGIN_ROOT}/processes/db-sync.md` exists to stop). `$WT_MIG_APPLY` is the registry's apply command, and the full report went to its stderr. It **reports only**; it never applies, and that is deliberate, because the other caller is an unattended remote chat message. To see the report again, or after changing something:

```bash
"$SCRIPTS/migrations.sh" check "$WT"    # reports only; never touches a database
```

There's no before-ref here — the worktree didn't sync, it was created — so the live signals are `UNAPPLIED` and `BRANCH-ONLY`. `$WT_MIG=clean` = nothing to do (a repo with no database is `none`; say nothing). `pending` = something to apply. Read it back, then **ask** before applying, and `record` only after a successful run:

```bash
"$SCRIPTS/migrations.sh" record "$WT"   # ONLY after the apply succeeded
```

Two things to get right, because they pull in opposite directions and the report tells you which one you're in:

- **`scope=repo`** (e.g. a connection string in the symlinked `.env`): this worktree shares **one dev database** with the primary checkout and every other worktree. `BRANCH-ONLY` migrations here are not a private change — applying them alters the schema every other work tree is running against. Say so before asking. Migrations already merged to main are the safe, wanted case.
- **`scope=worktree`** (e.g. a local D1 in `.wrangler/state`, which is **not** symlinked): this worktree has an **empty database of its own**. Every migration is pending and the app won't run until they're applied, so this is close to a required setup step rather than an optional catch-up. Expect `UNAPPLIED: UNKNOWN` and a full list — that's correct, not a bug.

If `apply=<none configured>`, list the pending files and surface the `note` with the manual command; don't invent one. A failing migration stops here and gets shown — never force, skip, or reset past it. And this step never fails the command: the worktree exists either way, so report the DB outcome next to that, not instead of it.

### Step 6 — Launch (per the mode from Step 1)

**`none` — do nothing.** Skip straight to Step 7. Don't open anything, don't offer to; the user asked for a worktree, not a session.

**`vscode` — open a window:**

```bash
code "$WT"
```

Use `code <path>`, **not** `open -a "Visual Studio Code" <path>`. The `code` CLI works both natively and inside a Remote-SSH / vscode-server session — in the SSH case it proxies back to local VS Code so the window opens on the user's machine. `open -a …` silently fails to do the useful thing over SSH.

**`rc` — a tmux session running Remote Control.** The session is named for the worktree (its branch); the launch ritual — start the detached session, clear the folder-trust prompt once if it appears (a brand-new worktree is a path Claude Code has never seen), capture the session URL — is the shared helper:

```bash
SESSION="<branch-name>"                    # rc-launch.sh swaps out tmux's forbidden characters
eval "$("$SCRIPTS/config.sh" 2>/dev/null)"
PLAIN=""; [ "${CC_REMOTE_CONTROL:-0}" = 1 ] || PLAIN=1   # capabilities.remote_control off → plain claude in tmux
OUT="$("$SCRIPTS/rc-launch.sh" ${PLAIN:+--plain} "$WT" "$SESSION")" || RC=$?
eval "$OUT"    # RC_SESSION, RC_URL (empty with --plain), RC_BRANCH
```

With Remote Control switched off (`capabilities.remote_control` in `cc.config.json`; absent = off), say so in one line: `rc` still opens the tmux session, as plain `claude`, and the attach command is the only handoff — there is no URL.

Typically ready in ~3 seconds. Two non-zero exits worth handling:

- **Exit 3** — a tmux session by that name already exists; nothing was launched and it wasn't clobbered. `$RC_SESSION` is still set (the sanitized name — the raw branch may contain `./:` characters tmux targets reject): report it, point at `tmux attach -t "$RC_SESSION"`, and if the user wanted the URL back, re-harvest it from the existing pane — `tmux capture-pane -p -t "$RC_SESSION" | grep -o 'https://claude.ai/code/session_[A-Za-z0-9]*'`. Re-running for the same branch is the usual cause.
- **Exit 4** — launched, but timed out waiting for *"remote-control is active"*. The helper's stderr shows the pane so the user can see what it's stuck on; don't guess at a URL, and say the worktree is fine regardless — the session is still running.

The two verified facts about session **names** live in `rc-launch.sh`'s header — short version: the Remote Control name derives from the **worktree directory** (the `--remote-control <name>` variants are all ignored, so don't pass them; naming the worktree for the branch is what makes the session identifiable), and once the session has a conversation Claude retitles it (e.g. `Sprint 429`), so match on `ListAgents`' `tmux <session>` column, not the launch name.

### Step 7 — Confirm

Output a short summary:
- What was created (issue / PR / explicit-branch worktree), the worktree path (`$WT`), the branch
- Which machine-local files were symlinked (and any skipped); if `node_modules` was linked, the shared-install warning
- **Where the dev database stands** — migrations applied, none needed, or still pending (how many). Under `scope=worktree` an unmigrated database means the app won't run there yet, so say that rather than implying the worktree is ready
- **How it launched**, per the mode — and in every case, the planning step is `/bp:issue-start $TARGET_NAME <num>`, which works for a sprint too (pass the **sprint issue's** number and it picks up the sub-issues, planning the batch as one):
  - `none` — nothing was launched; give the `cd "$WT"` and note they can re-run with `rc` or `vscode`
  - `vscode` — the window is opening; the extension can't follow into it, so plan **there**
  - `rc` — the tmux session name, `tmux attach -t "$RC_SESSION"`, and the `$RC_URL` on its own line (that's the phone/browser handoff). Say that this session can drive it directly — it's a peer in `ListAgents`, so `/bp:issue-start` can be handed over with `SendMessage` instead of retyped
- A reminder to reclaim it with `git -C "$TARGET_PATH" worktree remove "$WT"` once merged. Under `rc`, kill the tmux session too — `tmux kill-session -t "$RC_SESSION"`
