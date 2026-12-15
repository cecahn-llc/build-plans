#!/usr/bin/env bash
# Create a git worktree for an issue, a PR, or an explicit branch in a registered
# project — then symlink the machine-local files it needs and probe the dev
# database. The shared implementation behind /bp:worktree-start and a remote
# spawner that starts worktrees on this machine.
#
#   OUT="$(worktree-create.sh PROJECT NUMBER)" || RC=$?
#   eval "$OUT"        # WT_PATH WT_BRANCH WT_KIND WT_EXISTED WT_SYMLINKED
#                      # WT_SKIPPED WT_MIG WT_MIG_APPLY
#
# --find returns a SHORTER set — WT_PATH WT_BRANCH WT_KIND WT_EXISTED only. It
# neither symlinks nor probes the database, so those fields would be lies. Read
# them as "${WT_MIG:-}" after a --find, or `set -u` will abort the caller.
#
#   worktree-create.sh [--issue|--pr] PROJECT NUMBER
#   worktree-create.sh --branch NAME PROJECT
#   worktree-create.sh --find PROJECT NUMBER      # ask, don't create
#
# With a bare number and no --issue/--pr, the number is auto-detected: PR first,
# then issue. Pass the flag when you already know, to skip a `gh` round-trip.
#
# BRANCH NAMES are mechanical here: {number}-{kebab-of-title}, capped at 48
# chars on a word boundary. /bp:worktree-start used to let the model shorten the
# slug by hand ("Create a more robust skills structure" -> 548-robust-skills-
# structure); a script cannot make that judgement, so a caller that wants a
# hand-picked name passes --branch. The {number}- prefix is load-bearing either
# way — scripts/lib/stage.sh finds a branch by refs/heads/${ISSUE}-*.
#
# A NEW BRANCH STARTS FROM origin/main — unless the issue carries a `plan-<id>`
# label (applied by the build-plan commands when the sprint was filed, never
# retroactively): then it starts from the plan branch, origin/<prefix><id>-<slug>
# (`plan/` unless the registry sets plan_branch_prefix),
# and exit 2 names `/bp:build-plan <id>` when no such branch is on origin.
# main is NOT merged into the plan branch here — /bp:issue-start does that,
# attended, and pushes; one caller of this script is a remote chat message, which
# must not push anything.
#
# THE DATABASE IS PROBED, NEVER APPLIED. migrations.sh reports; applying is an
# explicit human yes, made by the caller. That holds doubly here because one
# caller is unattended: a remote chat message must not silently mutate a schema
# that, on a scope=repo project, every other work tree is running against.
# WT_MIG is none|clean|pending|unknown and WT_MIG_APPLY carries the registry's
# apply command (empty when none is configured); the full report goes to stderr.
# `unknown` means the probe itself failed (migrations.sh exited neither 0 nor
# 10) — treat it as "ask", never as "clean". Silently reading a failed probe as
# nothing-to-do is the drift processes/db-sync.md exists to prevent.
#
# --find answers "is there already a worktree for this?" without creating one.
# It exists because a caller that did NOT ask for a worktree still needs to know:
# git will not check out a branch that a worktree already holds, so seeding
# /bp:issue-start into the primary checkout for such an issue either errors or —
# worse — invents a second branch for it.
#
# Exit: 0 = the worktree is ready (whether created now or already present)
#       1 = --find only: no worktree exists for this. An answer, not a failure.
#       2 = usage, unknown project, the number resolves to neither PR nor issue,
#           or the issue is in a plan whose branch isn't on origin (nothing created)
#       4 = no usable worktree, for one of two reasons stderr distinguishes:
#           the branch is already checked out somewhere else (an ordinary
#           situation — go work in that tree), or git actually failed.
set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$SELF_DIR/plan-branch.sh"
TARGET_SH="$SELF_DIR/target.sh"
MIGRATIONS_SH="$SELF_DIR/migrations.sh"

KIND=""; BRANCH_OVERRIDE=""; FIND=""; PLAN_ID=""
while [ $# -gt 0 ]; do
  case "$1" in
    --find)    FIND=1; shift ;;
    --issue)   KIND="issue"; shift ;;
    --pr)      KIND="pr"; shift ;;
    --branch)  [ $# -ge 2 ] || { echo "worktree-create: --branch needs a value" >&2; exit 2; }
               BRANCH_OVERRIDE="$2"; KIND="branch"; shift 2 ;;
    --branch=*) BRANCH_OVERRIDE="${1#--branch=}"; KIND="branch"; shift ;;
    --)        shift; break ;;
    -*)        echo "worktree-create: unknown option: $1" >&2; exit 2 ;;
    *)         break ;;
  esac
done

PROJECT="${1:-}"; NUMBER="${2:-}"
[ -n "$PROJECT" ] || { echo "usage: worktree-create.sh [--issue|--pr|--branch NAME] PROJECT [NUMBER]" >&2; exit 2; }
if ! "$TARGET_SH" --list | grep -qxF "$PROJECT"; then
  { echo "worktree-create: '$PROJECT' is not a registered project. Known projects:"
    "$TARGET_SH" --list | sed 's/^/  /'; } >&2
  exit 2
fi
eval "$("$TARGET_SH" "$PROJECT")"

[ -n "$TARGET_WORKTREE_PARENT" ] || {
  echo "worktree-create: $PROJECT has no worktree_parent in the registry — it is not a worktree project" >&2; exit 2; }

# ── Work out the branch name ─────────────────────────────────────────────────
slugify() {   # "{number}-{kebab}", capped on a word boundary
  local num="$1" title="$2" slug
  slug="$(printf '%s' "$title" | tr '[:upper:]' '[:lower:]' \
    | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//')"
  # Only trim back to a word boundary when `cut` actually truncated. Running the
  # sed unconditionally dropped the last word of EVERY title: "Fix login
  # redirect bug" became 123-fix-login-redirect, and "Fix typo" became 7-fix.
  if [ "${#slug}" -gt 48 ]; then
    slug="$(printf '%s' "$slug" | cut -c1-48 | sed -E 's/-[^-]*$//; s/-+$//')"
  fi
  [ -n "$slug" ] || slug="work"
  printf '%s-%s' "$num" "$slug"
}

if [ "$KIND" = "branch" ]; then
  BRANCH="$BRANCH_OVERRIDE"
else
  [ -n "$NUMBER" ] || { echo "worktree-create: a number is required (or use --branch)" >&2; exit 2; }
  case "$NUMBER" in *[!0-9]*) echo "worktree-create: '$NUMBER' is not a number" >&2; exit 2 ;; esac
  [ -n "$TARGET_REPO" ] || { echo "worktree-create: $PROJECT has no GitHub repo; use --branch" >&2; exit 2; }

  if [ -z "$KIND" ] || [ "$KIND" = "pr" ]; then
    HEADREF="$(gh pr view "$NUMBER" -R "$TARGET_REPO" --json headRefName --jq '.headRefName' 2>/dev/null || true)"
    if [ -n "$HEADREF" ]; then
      KIND="pr"; BRANCH="$HEADREF"
    elif [ "$KIND" = "pr" ]; then
      # Explicit --pr that resolves to nothing must fail, not fall through to the
      # issue lookup — "check out PR 42" silently becoming a new issue branch off
      # origin/main is a worse answer than an error.
      echo "worktree-create: #$NUMBER is not a PR in $TARGET_REPO" >&2; exit 2
    fi
  fi
  if [ -z "${BRANCH:-}" ]; then
    # An existing branch for this issue wins over a freshly generated name.
    # Slugs here are mechanical, but /bp:issue-start and /bp:worktree-start let a model
    # shorten them by hand — so #9 may already be "9-soft-costs-budget-section"
    # while slugify would say "9-add-soft-costs-as-a-separate-budget". Generating
    # the second one would put a duplicate worktree on a duplicate branch for one
    # issue. The {number}- prefix is the shared convention (stage.sh matches
    # refs/heads/${ISSUE}-*), so use it to find what is already there.
    BRANCH="$(git -C "$TARGET_PATH" for-each-ref --format='%(refname:short)' \
                "refs/heads/$NUMBER-*" 2>/dev/null | head -1 || true)"
    if [ -z "$BRANCH" ]; then
      BRANCH="$(git -C "$TARGET_PATH" for-each-ref --format='%(refname:short)' \
                  "refs/remotes/origin/$NUMBER-*" 2>/dev/null | head -1 || true)"
      BRANCH="${BRANCH#origin/}"
    fi
    if [ -n "$BRANCH" ]; then
      KIND="issue"
    else
      # --find asks whether a tree ALREADY exists. No branch for this issue means
      # no worktree for it either, so answer now rather than paying for a `gh`
      # round-trip to name a branch nobody is going to create.
      [ -z "$FIND" ] || exit 1
      # Title and labels in one round-trip: the title names the branch, a plan-<id>
      # label decides where it starts (below).
      ISSUE_JSON="$(gh issue view "$NUMBER" -R "$TARGET_REPO" --json title,labels 2>/dev/null || true)"
      TITLE="$(printf '%s' "$ISSUE_JSON" | jq -r '.title // ""' 2>/dev/null || true)"
      [ -n "$TITLE" ] || { echo "worktree-create: #$NUMBER is neither a PR nor an issue in $TARGET_REPO" >&2; exit 2; }
      KIND="issue"; BRANCH="$(slugify "$NUMBER" "$TITLE")"
      PLAN_ID="$(printf '%s' "$ISSUE_JSON" | jq -r \
        '[.labels[]?.name | select(startswith("plan-")) | ltrimstr("plan-") | select(test("^[0-9]+$"))] | first // ""' \
        2>/dev/null || true)"
    fi
  fi
fi

# ── Where a new branch starts ────────────────────────────────────────────────
# Only consulted when a branch is created below (a PR or an existing issue
# branch has its own history). origin/main, unless the issue is filed into a
# build plan: then its plan branch, which /bp:build-plan-create pushed when the
# plan was opened. Resolved before anything is created, so a missing plan branch
# is a clean exit 2 — the slug is the plan's to choose, never guessed here.
START="origin/main"
if [ -n "$PLAN_ID" ]; then
  PFX="$(plan_branch_prefix)"
  git -C "$TARGET_PATH" fetch -q origin "+refs/heads/${PFX}*:refs/remotes/origin/${PFX}*" 2>/dev/null || true
  START="$(plan_branch_ref "$TARGET_PATH" "$PLAN_ID" --keep-origin || true)"
  [ -n "$START" ] || {
    echo "worktree-create: #$NUMBER carries plan-$PLAN_ID but origin has no $(plan_branch_name "$PLAN_ID" '*') branch — if the plan is active, /bp:build-plan $PROJECT $PLAN_ID recreates it from main; if it's complete, remove the label and the issue runs on the main route" >&2
    exit 2; }
fi

WT="$TARGET_WORKTREE_PARENT/$BRANCH"

# ── Create it (idempotent) ───────────────────────────────────────────────────
EXISTED=0

# --find: report an existing tree for this branch and stop. Never creates.
# Exit 1 means "none" — a plain answer, not a failure.
if [ -n "$FIND" ]; then
  FOUND="$(git -C "$TARGET_PATH" worktree list --porcelain 2>/dev/null \
    | awk -v b="branch refs/heads/$BRANCH" '/^worktree /{p=substr($0,10)} $0==b{print p}' | head -1)"
  [ -n "$FOUND" ] || exit 1
  [ "$FOUND" != "$TARGET_PATH" ] || exit 1      # the primary checkout is not a worktree answer
  printf 'WT_PATH=%q\nWT_BRANCH=%q\nWT_KIND=%q\nWT_EXISTED=%q\n' "$FOUND" "$BRANCH" "$KIND" 1
  exit 0
fi

# git refuses to check a branch out twice, and its own error ("already used by
# worktree at ...") reads as a plumbing failure rather than the ordinary
# situation it usually is: you are already working on that issue somewhere. Say
# that instead — the caller may be a phone.
INUSE="$(git -C "$TARGET_PATH" worktree list --porcelain 2>/dev/null \
  | awk -v b="branch refs/heads/$BRANCH" '/^worktree /{p=substr($0,10)} $0==b{print p}' | head -1)"
if [ -n "$INUSE" ] && [ "$INUSE" != "$WT" ]; then
  if [ "$INUSE" = "$TARGET_PATH" ]; then
    echo "worktree-create: branch '$BRANCH' is already checked out in $PROJECT's primary checkout — work there instead, or switch it to another branch first" >&2
  else
    echo "worktree-create: branch '$BRANCH' is already checked out at $INUSE — use that worktree" >&2
  fi
  exit 4
fi

if git -C "$TARGET_PATH" worktree list --porcelain | sed -n 's/^worktree //p' | grep -qxF "$WT"; then
  EXISTED=1
elif [ -e "$WT" ]; then
  echo "worktree-create: $WT already exists but is not a registered worktree — refusing to touch it" >&2
  exit 4
else
  mkdir -p "$TARGET_WORKTREE_PARENT"
  if [ "$KIND" = "pr" ]; then
    git -C "$TARGET_PATH" fetch -q origin "$BRANCH" 2>/dev/null || true
    git -C "$TARGET_PATH" worktree add -q "$WT" "$BRANCH" 2>/dev/null \
      || git -C "$TARGET_PATH" worktree add -q "$WT" -b "$BRANCH" "origin/$BRANCH" \
      || { echo "worktree-create: git worktree add failed for PR branch '$BRANCH'" >&2; exit 4; }
  elif git -C "$TARGET_PATH" show-ref --verify --quiet "refs/heads/$BRANCH"; then
    git -C "$TARGET_PATH" worktree add -q "$WT" "$BRANCH" \
      || { echo "worktree-create: git worktree add failed for existing branch '$BRANCH'" >&2; exit 4; }
  elif git -C "$TARGET_PATH" show-ref --verify --quiet "refs/remotes/origin/$BRANCH"; then
    # The issue's branch exists on origin but not here (pushed from another
    # machine). Start the local branch from it — starting from main instead
    # would silently drop that work out of the checkout. Fetch it first — the
    # remote-tracking ref is only as fresh as this clone's last fetch.
    git -C "$TARGET_PATH" fetch -q origin "$BRANCH" 2>/dev/null || true
    git -C "$TARGET_PATH" worktree add -q -b "$BRANCH" "$WT" "origin/$BRANCH" \
      || { echo "worktree-create: git worktree add failed for remote branch '$BRANCH'" >&2; exit 4; }
  else
    [ "$START" != origin/main ] || git -C "$TARGET_PATH" fetch -q origin main 2>/dev/null || true
    git -C "$TARGET_PATH" worktree add -q -b "$BRANCH" "$WT" "$START" \
      || { echo "worktree-create: git worktree add failed for new branch '$BRANCH' off $START" >&2; exit 4; }
  fi
fi

# ── Symlink the machine-local files a fresh tree is missing ──────────────────
# Symlink, don't copy, so edits in the main repo propagate. `ln -sf` is
# idempotent, so this is safe to re-run on an existing worktree.
SYMLINKED=""; SKIPPED=""
if [ -n "${TARGET_SYMLINKS:-}" ]; then
  # tr, not `for f in $TARGET_SYMLINKS` — this file is bash, but the same list is
  # iterated by zsh callers elsewhere, and zsh does not word-split unquoted vars.
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if [ ! -e "$TARGET_PATH/$f" ]; then
      SKIPPED="${SKIPPED:+$SKIPPED }$f(no source)"
    elif [ -e "$WT/$f" ] && [ ! -L "$WT/$f" ]; then
      # `ln -sfn src dst` on a REAL directory exits 0 and creates dst/src inside
      # it rather than replacing it — so a worktree where someone ran `npm
      # install` would keep its own node_modules, gain a junk nested link, and be
      # reported as linked. Refuse instead. Deleting a real directory to make
      # room for a symlink is not something to do to an unattended caller.
      SKIPPED="${SKIPPED:+$SKIPPED }$f(real file present)"
    else
      ln -sfn "$TARGET_PATH/$f" "$WT/$f" && SYMLINKED="${SYMLINKED:+$SYMLINKED }$f"
    fi
  done < <(printf '%s\n' "$TARGET_SYMLINKS" | tr ' ' '\n')
fi

# ── Probe the dev database (report only) ─────────────────────────────────────
MIG="none"
if [ -n "${TARGET_MIGRATIONS_DIR:-}" ]; then
  MIG_RC=0
  MIG_REPORT="$("$MIGRATIONS_SH" check "$WT" 2>&1)" || MIG_RC=$?
  [ -z "$MIG_REPORT" ] || printf '%s\n' "$MIG_REPORT" >&2
  case "$MIG_RC" in
    10) MIG="pending" ;;
    0)  MIG="clean" ;;
    *)  MIG="unknown" ;;
  esac
fi

printf 'WT_PATH=%q\nWT_BRANCH=%q\nWT_KIND=%q\nWT_EXISTED=%q\n' "$WT" "$BRANCH" "$KIND" "$EXISTED"
printf 'WT_SYMLINKED=%q\nWT_SKIPPED=%q\n' "$SYMLINKED" "$SKIPPED"
printf 'WT_MIG=%q\nWT_MIG_APPLY=%q\n' "$MIG" "${TARGET_MIGRATIONS_APPLY:-}"
exit 0
