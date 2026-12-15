---
description: Make local commits on the current branch with smart single-vs-multi-commit support. Local-only by default; pass --push to publish (the guarded path to the remote is /bp:pr). Execution-plane — normally run inside the repo/worktree, but target-aware so it can be driven from the hub.
argument-hint: "[project] [--push]"
allowed-tools: Bash, Read, Grep, Glob
---

## Step 0 — Resolve the work tree (execution-plane: operate where you are)

`commit` acts on the **current git work tree** — the worktree or repo you're in — not necessarily the registry's main-repo path. Resolve a `WORKDIR`:

```bash
SCRIPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/scripts"; eval "$("$SCRIPTS/config.sh")"
# --push is opt-in; strip it before resolving the target. Parse without relying on
# unquoted word-splitting (bash splits $ARGUMENTS, zsh does not) so this is portable.
PUSH=0; case " $ARGUMENTS " in *" --push "*) PUSH=1 ;; esac
ARGS="$(printf '%s' "$ARGUMENTS" | sed 's/[[:space:]]*--push[[:space:]]*/ /g')"
FIRST="$(printf '%s' "$ARGS" | tr -s '[:blank:]' ' ' | sed 's/^ //' | cut -d' ' -f1)"   # cut, not awk '{print $1}': Claude Code substitutes positional args into $1
if [ -n "$FIRST" ] && "$SCRIPTS/target.sh" --list | grep -qxF "$FIRST"; then
  eval "$("$SCRIPTS/target.sh" "$FIRST")"            # explicit hub target → its main repo
  WORKDIR="$TARGET_PATH"
elif git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  WORKDIR="$(git rev-parse --show-toplevel)"                     # in a repo/worktree → operate HERE
  eval "$("$SCRIPTS/target.sh")" 2>/dev/null || true # best-effort $TARGET_REPO/$TARGET_PROFILE (matches worktrees)
else
  echo "Not inside a repo and no project named."; "$SCRIPTS/target.sh" --list; exit 2
fi
[ -z "${TARGET_REPO:-}" ] && TARGET_REPO="$(git -C "$WORKDIR" remote get-url origin 2>/dev/null | sed -E 's#.*github\.com[:/]##; s#\.git$##')"
```

After this you have `$WORKDIR` (where git acts) and `$TARGET_REPO` (for `gh`). All git below uses `git -C "$WORKDIR" ...`; GitHub uses `gh ... -R "$TARGET_REPO"`.

## Current context

```bash
git -C "$WORKDIR" branch --show-current
git -C "$WORKDIR" status
git -C "$WORKDIR" diff --stat
git -C "$WORKDIR" diff --staged --stat
git -C "$WORKDIR" log --oneline -5
```

## Your task

Commit the current changes cleanly.

### Step 1 — Assess the changes

Review the `status` and `diff --stat` output above. Group the changes by logical concern:
- Are all changes part of one coherent unit of work?
- Or do they span multiple distinct topics (e.g. a bug fix + an unrelated refactor)?

If there's nothing to commit, say so and stop.

### Step 2 — Single or multiple commits?

**If all changes are one coherent unit:** proceed with a single commit.

**If changes span multiple distinct concerns:** ask the user:
> "I see changes across a few different areas. Would you like me to create separate commits for each, or bundle everything into one?"

If separate commits: work through each group one at a time.

### Step 3 — Stage and commit

For each commit:

1. Stage the relevant files:
   ```bash
   git -C "$WORKDIR" add path/to/file1 path/to/file2
   ```

2. Write a commit message that:
   - Uses present tense ("Add feature", not "Added feature")
   - Keeps the subject line under 72 characters
   - Accurately describes what changed and why
   - Follows the style of recent commits on this repo (see the `log` output above)

3. Create the commit using a HEREDOC:
   ```bash
   git -C "$WORKDIR" commit -m "$(cat <<'EOF'
   Subject line here

   Optional body with more detail if needed.
   EOF
   )"
   ```

### Step 4 — Publish only when explicitly asked (`--push`)

`/bp:commit` is **local by default** — it does not touch the remote. The single guarded path to the remote is `/bp:pr`, which syncs `origin/main` into the branch *before* pushing so conflicts surface locally, not on an open PR.

- **Default (no `--push`, i.e. `$PUSH` is `0`):** do **not** push. Skip to step 5.
- **`--push` given (`$PUSH` is `1`):** the user has explicitly opted into publishing these commits onto the current branch:
  ```bash
  git -C "$WORKDIR" push -u origin HEAD
  ```
  Note: this is a direct push and **does not sync `origin/main` first** — it's an escape hatch for adding commits to an already-open PR. For new work, prefer `/bp:pr`, which guards the push with a main-sync.

### Step 5 — Report

Show what was committed:

```bash
git -C "$WORKDIR" log --oneline -5
```

Then check the review signal and **nudge lightly** (don't block — `/bp:commit` nudges, `/bp:pr` enforces; see `${CLAUDE_PLUGIN_ROOT}/processes/issue-pipeline.md`):

```bash
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}")" 2>/dev/null || true
```

- If `$STAGE_GATE` is `warn` (these commits aren't covered by a current `/bp:review`), add one line: "ℹ️ Not yet reviewed — run `/bp:review` before `/bp:pr` (it reviews the diff, drives the UI, and auto-fixes the obvious findings in a separate commit; `--no-fix` to just report)." Otherwise (including when unset because the repo isn't registered) say nothing. The parenthetical matters because `/bp:review` is no longer read-only — someone who just made a deliberately local commit deserves to know the next command will add commits of its own.
- If `$STAGE_FEEDBACK_OPEN` is greater than `0`, add one line naming them: "ℹ️ Feedback still open on #`$STAGE_FEEDBACK_LIST` — close it once the decision's made; a PR is too late to ask." One line, once, no chasing. When it's `0` or unset, say nothing — all-closed means the conversation happened and the subject is finished (`${CLAUDE_PLUGIN_ROOT}/processes/feedback-before-code.md`).

**If you did not push (default):** report the local commit(s) and that nothing was pushed. Then point the way forward:
- Run `/bp:pr` to sync `origin/main` and publish (creates the PR if one doesn't exist).
- Or `/bp:commit --push` to push these commits directly onto an already-open PR.

**If you pushed (`--push`):** check whether a PR already exists for this branch:

```bash
gh pr list -R "$TARGET_REPO" --head "$(git -C "$WORKDIR" branch --show-current)" --json number,url,state,title
```

- **If a PR exists:** note that the new commits have been pushed to it and show the PR URL.
- **If no PR exists:** mention they can run `/bp:pr` to create one (which will also sync main first).
