#!/usr/bin/env bash
# Merge a clean plan-route sprint PR into its plan branch — one merge per plan at a time, and only when
# the review is fresh against the plan branch as it is NOW. /bp:pr Step 7.6 calls it; it never merges main.
#
#   (cd <the sprint's work tree> && scripts/lib/plan-merge.sh [PROJECT] <pr-number>)   # it reads the cwd's tree
#
# Why a script and not prose: with lanes (#110; plan 1's lanes ADR) two sprints of one plan reach their
# PRs independently. When lane A merges, lane B's clean review was taken against an older plan branch —
# merging it would self-merge code nobody reviewed against A's. So, under a per-plan lock:
#   1. the PR must be on the plan route (base = the plan branch, not main, not a --base lane), its review
#      clean (stage.sh's STAGE_REVIEW_CLEAN), and not a draft;
#   2. the plan branch's tip on origin must equal the `base_sha:` the review recorded;
#   3. then `gh pr merge --merge --match-head-commit <reviewed_sha>` — GitHub merges only if the PR's head
#      on origin IS the commit that was reviewed, never a later push nobody reviewed.
# A moved base is not a failure: the caller syncs the plan branch in, re-reviews, and runs /bp:pr again.
#
# The lock is a directory in the repo's git common dir — shared by every worktree of the repo on this
# machine, which is where a plan's lanes run. Held for this script's life; a holder whose pid is gone is
# stale and reclaimed. Waits up to CC_MERGE_WAIT seconds (default 600) for another lane's merge.
#
# Prints MERGE_RESULT=merged|base-moved|held and MERGE_REASON=<one line>.
# Exit: 0 merged · 10 base moved (sync, /bp:review, /bp:pr again) · 11 held (a condition failed — see reason)
#       2 usage / no target. Every exit but 2 prints MERGE_RESULT — a git or network failure is `held`.
# Test seams: CC_STAGE_SH, CC_MERGE_WAIT.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$DIR/plan-branch.sh"
STAGE_SH="${CC_STAGE_SH:-$DIR/stage.sh}"
WAIT="${CC_MERGE_WAIT:-600}"

NAME="" PR=""
for a in "$@"; do case "$a" in *[!0-9]*) NAME="$a" ;; *) PR="$a" ;; esac; done
[ -n "$PR" ] || { echo "usage: plan-merge.sh [project] <pr-number>" >&2; exit 2; }

say() { printf 'MERGE_RESULT=%s\nMERGE_REASON=%q\n' "$1" "$2"; }
held() { say held "$1"; exit 11; }

eval "$("$STAGE_SH" ${NAME:+"$NAME"} --refresh 2>/dev/null)" || true
[ "${STAGE_UNREGISTERED:-0}" = 1 ] && { echo "plan-merge: not a registered repo" >&2; exit 2; }
[ "${STAGE_ROUTE_OK:-0}" = 1 ] || held "${STAGE_ROUTE_STOP:-the route is unknown}"
eval "$("$DIR/target.sh" ${NAME:+"$NAME"} 2>/dev/null)" || { echo "plan-merge: no target" >&2; exit 2; }

PB="${STAGE_PLAN_BRANCH:-}"
[ -n "$(plan_branch_id "${STAGE_BASE_BRANCH:-main}")" ] || held "the base is ${STAGE_BASE_BRANCH:-main}, not a plan branch — nothing merges here but into a plan branch"
[ "$STAGE_BASE_BRANCH" = "$PB" ] || held "the base is $STAGE_BASE_BRANCH, not the issue's plan branch ($PB) — a --base lane is a person's merge"
[ "${STAGE_REVIEW_CLEAN:-0}" = 1 ] || held "the review at HEAD isn't clean (stale, blocked, or a count above zero) — /bp:review, then /bp:pr"
# The PR's REAL base and draft state, in one query — gh merges into the base the PR has, not the one the
# label implies: a labelled issue whose PR was opened against main must never be merged here.
PRV="$(gh pr view "$PR" -R "$TARGET_REPO" --json isDraft,baseRefName --jq '"\(.isDraft) \(.baseRefName)"' 2>/dev/null || echo "unknown ?")"
DRAFT="${PRV%% *}"; PR_BASE="${PRV#* }"
[ "$PR_BASE" = "$PB" ] || held "the PR targets $PR_BASE, not the plan branch $PB — nothing merges here but into the issue's plan branch"
[ "$DRAFT" = false ] || held "the PR is a draft (or unreadable: $DRAFT) — the Loom gate holds it"
BASE_SHA_REVIEWED="$(grep -m1 '^base_sha:' "$STAGE_REVIEW_DOC" 2>/dev/null | sed 's/^base_sha:[[:space:]]*//; s/"//g' || true)"
[ -n "$BASE_SHA_REVIEWED" ] || held "the review doc has no base_sha: (it predates lanes) — /bp:review again, then /bp:pr"

[ -n "${STAGE_REVIEW_SHA:-}" ] || held "the review doc has no reviewed_sha — /bp:review again"
WT="$(git rev-parse --show-toplevel)"
. "$DIR/plan-lock.sh"
trap plan_lock_release EXIT
plan_lock_take "$WT" "$STAGE_PLAN_ID" "$WAIT" "merge ${STAGE_BRANCH:-?}" \
  || held "another merge or refresh of $PB is in flight ($(plan_lock_owner)) — /bp:pr again shortly"

git -C "$WT" fetch -q origin "+refs/heads/$PB:refs/remotes/origin/$PB" 2>/dev/null \
  || held "couldn't fetch $PB from origin (offline?) — the PR stays open; /bp:pr again"
TIP="$(git -C "$WT" rev-parse --verify --quiet "origin/$PB" 2>/dev/null)" || held "origin/$PB doesn't resolve after the fetch — the PR stays open"
case "$TIP" in
  "$BASE_SHA_REVIEWED"*) ;;
  *) say base-moved "$PB moved since the review (reviewed against ${BASE_SHA_REVIEWED:0:7}, now ${TIP:0:7}) — merge it in (Step 2), /bp:review, then /bp:pr again"; exit 10 ;;
esac
# And the reviewed commit must CONTAIN that tip: a review recorded after the other lane merged, on a branch
# that never merged it in, covered only its own diff — the two together were never reviewed.
git -C "$WT" merge-base --is-ancestor "$TIP" "$STAGE_REVIEW_SHA" 2>/dev/null \
  || { say base-moved "the reviewed commit ${STAGE_REVIEW_SHA:0:7} doesn't contain $PB's tip ${TIP:0:7} — merge it in (Step 2), /bp:review, then /bp:pr again"; exit 10; }
gh pr merge "$PR" -R "$TARGET_REPO" --merge --match-head-commit "$STAGE_REVIEW_SHA" >/dev/null \
  || held "gh pr merge refused — most often the PR's head on origin isn't the reviewed commit ${STAGE_REVIEW_SHA:0:7} (push it: /bp:pr), else see gh; the PR stays open"
# Fetch the plan branch again: its tip moving is what changes stage.sh's cache key (every origin ref is in it),
# so the turn-end's cached read sees the merge and the run reaches done — not a cached "PR open" (#146).
git -C "$WT" fetch -q origin "+refs/heads/$PB:refs/remotes/origin/$PB" 2>/dev/null || true
say merged "merged into $PB at a base its review was taken against"
