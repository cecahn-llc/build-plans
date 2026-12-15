#!/usr/bin/env bash
# Report the issue-pipeline stage for a target + issue/branch by probing durable
# artifacts (branch, commits, plan doc, review doc, PR). Read-only. No fetch — uses
# whatever the local refs already say; commands that need fresh refs fetch themselves.
#
#   eval "$(scripts/lib/stage.sh [NAME] [--issue N] [--branch BR] [--base REF])"
#
# Resolves the target via target.sh (NAME, or the repo containing $PWD), then evaluates
# the issue's branch (from --branch, or the {N}-* branch, or the current branch).
#
# Exports:
#   STAGE_BRANCH STAGE_ISSUE STAGE_HAS_BRANCH STAGE_COMMITS
#   STAGE_PLAN_ID STAGE_PLAN_BRANCH   — the build plan the issue is filed into (label `plan-<id>`)
#                                       and its branch `<prefix><id>-<slug>` (`plan/` by default) on origin, or empty
#   STAGE_PLAN_FOLDER                 — `<id>-<slug>`: the plan branch less its prefix, the plan's docs folder
#   STAGE_PLAN_UNKNOWN  (1: the route couldn't be read — the label lookup failed, or this script
#                        died before it got that far; consumers stop, never guess)
#   STAGE_PLAN_MISSING  (1: labelled, but no plan branch on origin — stop)
#   STAGE_ROUTE_OK      (1: the route is known and usable — the one thing a consumer checks; unset or
#                        0 → print STAGE_ROUTE_STOP and stop. An unregistered repo is OK: main route)
#   STAGE_ROUTE_STOP    — when the route isn't OK, the one message every consumer prints before it
#                         stops; empty otherwise. Emitted from an EXIT trap, so a death anywhere reports it.
#   STAGE_UNREGISTERED  (1: no registered target — nothing else is exported; every use falls back to main)
#   STAGE_BASE STAGE_BASE_BRANCH STAGE_BASE_SOURCE — what the branch is measured against: a REF for
#                                       ranges (`origin/plan/3-foo`, `origin/main`), the bare branch
#                                       name for `gh pr create --base`, and where it came from
#                                       (flag | review | plan | pr | main)
#   STAGE_BASE_SHA                    — the base ref's tip now (a lane compares it with the review's)
#   STAGE_REVIEW_BASE_SHA             — the base's tip the current review recorded (`base_sha:`), or empty
#   STAGE_BASE_MOVED    (1: a review exists, recorded a base_sha, and the base has moved since — the
#                        merge race: sync, re-review, /bp:pr again)
#   STAGE_MERGE_BASE                  — merge-base SHA of STAGE_BASE and the branch
#   STAGE_PLAN_DOC STAGE_HAS_PLAN
#   STAGE_REVIEW_DOC STAGE_HAS_REVIEW STAGE_REVIEW_SHA STAGE_REVIEW_FRESH
#   STAGE_REVIEW_BLOCKED  (true|false — the current review's policy matched a `block` row)
#   STAGE_REVIEW_CLEAN    (1|0 — fresh, unblocked, every review-by-policy.md §7 count clean, no narrowed scope)
#   STAGE_BROWSER_DOC STAGE_HAS_BROWSER STAGE_BROWSER_SHA STAGE_BROWSER_FRESH
#   STAGE_PR_NUMBER STAGE_PR_STATE        (none|open|merged)
#   STAGE_FEEDBACK_OPEN STAGE_FEEDBACK_LIST  — open `feedback` sub-issues (count, "12,13")
#   STAGE_CURRENT  (define|start|build|review|pr|done)  — furthest stage reached
#   STAGE_GATE     (proceed|warn)                       — warn = un-reviewed work present
# Flags: --issue N · --branch BR · --base REF (measure against REF) · --plan <id|none> (the caller
# already knows the route — skip the label lookup; `none` = main route) · --cache (reuse this work
# tree's tmp/stage.env when it was written for the same branch, HEAD and flags in the last 30 minutes;
# otherwise compute and write it) · --refresh (compute and write it regardless). One `gh` query per
# fact per COMMAND, by the quality policy: a command's first read is
# --refresh, its later reads --cache, and a step that changes a fact (opening the PR) --refresh again.
# See processes/issue-pipeline.md. Exit 2 = couldn't resolve a target.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$DIR/plan-branch.sh"

NAME="" ISSUE="" BRANCH="" BASE_OVERRIDE="" PLAN_OVERRIDE="" CACHE=""
ARGS_KEY="$*"
while [ $# -gt 0 ]; do
  case "$1" in
    --cache)    CACHE=read;  shift ;;
    --refresh)  CACHE=write; shift ;;
    --issue)    ISSUE="${2:-}";  shift 2 ;;
    --branch)   BRANCH="${2:-}"; shift 2 ;;
    --base)     BASE_OVERRIDE="${2:-}"; shift 2 ;;
    --plan)     PLAN_OVERRIDE="${2:-}"; shift 2 ;;
    --issue=*)  ISSUE="${1#*=}";  shift ;;
    --branch=*) BRANCH="${1#*=}"; shift ;;
    --base=*)   BASE_OVERRIDE="${1#*=}"; shift ;;
    --plan=*)   PLAN_OVERRIDE="${1#*=}"; shift ;;
    -*)         shift ;;
    *)          [ -z "$NAME" ] && NAME="$1"; shift ;;
  esac
done

# The route is reported from an EXIT trap: until the normal emit at the bottom has run, any exit —
# a target that won't resolve, a `set -e` death in a git or gh call — prints STAGE_PLAN_UNKNOWN=1 and
# the stop message, so a consumer's `eval "$(stage.sh)" 2>/dev/null || true` stops on "route unknown"
# instead of finding nothing set and defaulting to main (#91).
EMITTED=0
route_stop_unknown() {
  if [ -n "${PLAN_LOOKUP_FAILED:-}" ]; then
    printf 'Could not read #%s'"'"'s labels (gh offline, unauthenticated or rate-limited) — the route is unknown, not main. Fix gh and run this again.' "${ISSUE:-?}"
  else
    printf 'stage.sh stopped before it could read the route of %s — the route is unknown, not main. Run it by hand to see why: %s %s' \
      "${ISSUE:+#$ISSUE}${ISSUE:-this branch}" "$0" "$ARGS_KEY"
  fi
}
on_exit() {
  [ -n "${OUT:-}" ] && rm -f "$OUT"
  [ "$EMITTED" = 1 ] && return 0
  if [ "${UNREGISTERED:-0}" = 1 ]; then printf 'export STAGE_UNREGISTERED=1\nexport STAGE_ROUTE_OK=1\n'; return 0; fi
  printf 'export STAGE_PLAN_UNKNOWN=1\nexport STAGE_ROUTE_OK=0\nexport STAGE_ROUTE_STOP=%q\n' "$(route_stop_unknown)"
}
trap on_exit EXIT

# Resolve the target (explicit NAME or cwd). target.sh prints export lines or exits 2.
# Only "no name given, and this directory isn't a registered repo" (target.sh exit 2) is unregistered —
# the main route, as before. A NAME that won't resolve, or a registry that can't be read (exit 1, a jq
# failure), is the route unknown: a registered plan sprint must never fall back to main (#91).
TRC=0; TARGET_EXPORTS="$("$DIR/target.sh" "$NAME" 2>/dev/null)" || TRC=$?
if [ "$TRC" != 0 ]; then
  echo "stage.sh: could not resolve a target (name='$NAME', target.sh exit $TRC)" >&2
  [ -z "$NAME" ] && [ "$TRC" = 2 ] && UNREGISTERED=1
  exit 2
fi
eval "$TARGET_EXPORTS"

# Inspect the current work tree if it belongs to the target (main repo or a worktree),
# otherwise the registry's main repo.
WORKDIR="$TARGET_PATH"
TOP="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [ -n "$TOP" ]; then
  if [ "$TOP" = "$TARGET_PATH" ]; then WORKDIR="$TOP"
  elif [ -n "${TARGET_WORKTREE_PARENT:-}" ] && [ "${TOP#"$TARGET_WORKTREE_PARENT"/}" != "$TOP" ]; then WORKDIR="$TOP"
  fi
fi
g() { git -C "$WORKDIR" "$@"; }

# Resolve the branch to evaluate.
cur="$(g branch --show-current 2>/dev/null || true)"
if [ -z "$BRANCH" ]; then
  if [ -n "$ISSUE" ]; then
    if printf '%s' "$cur" | grep -q "^${ISSUE}-"; then
      BRANCH="$cur"
    else
      BRANCH="$(g for-each-ref --format='%(refname:short)' \
        "refs/heads/${ISSUE}-*" "refs/remotes/origin/${ISSUE}-*" 2>/dev/null \
        | head -1 | sed 's#^origin/##' || true)"
    fi
  else
    BRANCH="$cur"
  fi
fi
[ -z "$ISSUE" ] && ISSUE="$(printf '%s' "$BRANCH" | grep -oE '^[0-9]+' || true)"

# Resolve a usable git ref for the branch (local first, else remote).
REF=""
if [ -n "$BRANCH" ]; then
  if   g rev-parse --verify --quiet "refs/heads/$BRANCH"         >/dev/null 2>&1; then REF="$BRANCH"
  elif g rev-parse --verify --quiet "refs/remotes/origin/$BRANCH" >/dev/null 2>&1; then REF="origin/$BRANCH"
  fi
fi
HAS_BRANCH=0; [ -n "$REF" ] && HAS_BRANCH=1

# The per-command cache (#91): tmp/stage.env, keyed on the branch, its tip and the flags. Only in a
# work tree whose tmp/ is gitignored — never a file that would dirty the tree.
CACHE_FILE="${CC_STAGE_CACHE:-$WORKDIR/tmp/stage.env}"   # the runner passes its own, so it never evicts a session's entry
# The key also carries what can change without a commit: the review and browser docs (written after a
# command's first read) and every origin ref's tip (a merge into the base, a fetch). A PR opened since is
# the one fact it can't see — the step that opens one reads --refresh. A numeric --plan only skips a
# query and is dropped from the key; `--plan none` changes the answer and stays in it.
mt() { [ -f "$1" ] && date -r "$1" +%s 2>/dev/null || echo 0; }   # date -r: the same on BSD and GNU
# The plan doc and the run's receipts (tmp/plans/<issue>-*.md, tmp/runs/<issue>.*) are in it too: a cached
# "no plan" outlived a posted plan by up to 30 minutes and kept the runner prompting /bp:issue-start (#146).
pm() { [ -n "$ISSUE" ] || { echo 0; return; }; ls -1 "$WORKDIR/tmp/plans/$ISSUE"-*.md "$WORKDIR/tmp/runs/$ISSUE".* 2>/dev/null | while read -r f; do printf '%s:%s ' "$f" "$(mt "$f")"; done | shasum | cut -c1-8; }
CACHE_KEY="$BRANCH@$( [ -n "$REF" ] && g rev-parse "$REF" 2>/dev/null || echo none) $(printf '%s' "$ARGS_KEY" | sed -E 's/(^| )--(cache|refresh)( |$)/ /g; s/(^| )--plan(=| )[0-9]+/ /g; s/  +/ /g; s/^ //; s/ $//') r$(mt "$WORKDIR/tmp/reviews/$BRANCH.md") b$(mt "$WORKDIR/tmp/browser-tests/$BRANCH.md") p$(pm) o$(g for-each-ref --format='%(objectname)' refs/remotes/origin 2>/dev/null | shasum | cut -c1-12)"
if [ -n "$CACHE" ] && ! g check-ignore -q tmp/stage.env 2>/dev/null; then CACHE=""; fi
if [ "$CACHE" = read ] && [ -f "$CACHE_FILE" ] && [ -z "$(find "$CACHE_FILE" -mmin +30 2>/dev/null)" ] \
   && [ "$(sed -n 's/^# key: //p' "$CACHE_FILE" | head -1)" = "$CACHE_KEY" ]; then
  EMITTED=1; grep -v '^#' "$CACHE_FILE"; exit 0
fi

# Plan doc — <workdir>/tmp/plans/<issue>-*.md (the Start-stage signal). Repo-local and
# gitignored: these are per-branch working artifacts, not docs-home documentation.
PLAN_DOC=""; HAS_PLAN=0
if [ -n "$ISSUE" ]; then
  PLAN_DOC="$(ls -1 "$WORKDIR/tmp/plans/${ISSUE}-"*.md 2>/dev/null | head -1 || true)"
  [ -n "$PLAN_DOC" ] && HAS_PLAN=1
fi

# Review doc — <workdir>/tmp/reviews/<branch>.md, current iff reviewed_sha matches the branch
# tip. Per-worktree by design: the diff being reviewed lives in that work tree.
REVIEW_DOC=""; HAS_REVIEW=0; REVIEW_SHA=""; REVIEW_BASE_SHA=""; REVIEW_FRESH=0; REVIEW_BLOCKED=false; REVIEW_BASE=""; REVIEW_CLEAN=0
if [ -n "$BRANCH" ]; then
  REVIEW_DOC="$WORKDIR/tmp/reviews/$BRANCH.md"
  if [ -f "$REVIEW_DOC" ]; then
    HAS_REVIEW=1
    REVIEW_SHA="$(grep -m1 '^reviewed_sha:' "$REVIEW_DOC" 2>/dev/null | sed 's/^reviewed_sha:[[:space:]]*//; s/"//g' || true)"
    # `blocked: true` is written by /bp:review when a policy `block` row matched (processes/review-by-policy.md §2).
    # /bp:pr treats it as a stop, not a warn. Anything but the literal `true` reads as false.
    REVIEW_BLOCKED="$(grep -m1 '^blocked:' "$REVIEW_DOC" 2>/dev/null | sed 's/^blocked:[[:space:]]*//; s/"//g' || true)"
    [ "$REVIEW_BLOCKED" = true ] || REVIEW_BLOCKED=false
    # `base_override:` is written only when the review was run with an explicit `--base`. When the doc
    # is fresh it becomes the base for every consumer (below), so a branch reviewed with
    # `--base origin/74-feature` is synced with and PR'd against that branch too. The plain `base:`
    # every review writes is a record, never carried: a review taken on the main route must not pin
    # a later-labelled sprint to origin/main (#91).
    REVIEW_BASE_SHA="$(grep -m1 '^base_sha:' "$REVIEW_DOC" 2>/dev/null | sed 's/^base_sha:[[:space:]]*//; s/"//g' || true)"
    REVIEW_BASE="$(grep -m1 '^base_override:' "$REVIEW_DOC" 2>/dev/null | sed 's/^base_override:[[:space:]]*//; s/"//g' || true)"
    if [ -n "$REVIEW_SHA" ] && [ -n "$REF" ]; then
      HEAD_SHA="$(g rev-parse "$REF" 2>/dev/null || true)"
      case "$HEAD_SHA" in "$REVIEW_SHA"*) [ -n "$HEAD_SHA" ] && REVIEW_FRESH=1 ;; esac
    fi
    # Clean — the state in which /bp:pr may merge a plan-route PR on its own (#100): fresh, not blocked,
    # nothing raised, no new class, no short criterion, every criterion verified, scope not narrowed.
    # Counts are the review-by-policy.md §7 frontmatter; a missing count reads as not clean.
    if [ "$REVIEW_FRESH" = 1 ] && [ "$REVIEW_BLOCKED" = false ]; then
      fm() { grep -m1 "^$1:" "$REVIEW_DOC" 2>/dev/null | sed "s/^$1:[[:space:]]*//; s/\"//g" || true; }
      RAISED="$(fm findings_raised)"; NEWC="$(fm new_classes)"; SHORT="$(fm criteria_short)"
      TOTAL="$(fm criteria_total)"; VERIFIED="$(fm criteria_verified)"
      if [ "$RAISED" = 0 ] && [ "$NEWC" = 0 ] && [ "$SHORT" = 0 ] \
         && [ -n "$TOTAL" ] && [ "$TOTAL" != 0 ] && [ "$TOTAL" = "$VERIFIED" ] \
         && ! grep -q '^Scope narrowed:' "$REVIEW_DOC"; then
        REVIEW_CLEAN=1
      fi
    fi
  fi
fi

# Browser-test doc — <workdir>/tmp/browser-tests/<branch>.md, current iff tested_sha matches the
# branch tip. Per-worktree, gitignored — the evidence for the diff living in that work tree. Same
# freshness shape as the review doc; consumed by /bp:pr as a warn, not a review-blocking stage.
BROWSER_DOC=""; HAS_BROWSER=0; BROWSER_SHA=""; BROWSER_FRESH=0
if [ -n "$BRANCH" ]; then
  BROWSER_DOC="$WORKDIR/tmp/browser-tests/$BRANCH.md"
  if [ -f "$BROWSER_DOC" ]; then
    HAS_BROWSER=1
    BROWSER_SHA="$(grep -m1 '^tested_sha:' "$BROWSER_DOC" 2>/dev/null | sed 's/^tested_sha:[[:space:]]*//; s/"//g' || true)"
    if [ -n "$BROWSER_SHA" ] && [ -n "$REF" ]; then
      HEAD_SHA="$(g rev-parse "$REF" 2>/dev/null || true)"
      case "$HEAD_SHA" in "$BROWSER_SHA"*) [ -n "$HEAD_SHA" ] && BROWSER_FRESH=1 ;; esac
    fi
  fi
fi

# PR state — prefer an open PR, else a merged one (a branch usually has 0–1). One query for
# the one fact, never two: `--state all` and pick in the jq (closed-unmerged PRs are dropped).
# The base is read alongside: a PR into the plan branch (`<prefix><id>-…`) is the read-side fallback for the plan
# lookup below.
PR_NUMBER=""; PR_STATE="none"; PR_BASE=""
if [ -n "$BRANCH" ] && [ -n "${TARGET_REPO:-}" ] && command -v gh >/dev/null 2>&1; then
  pr="$(gh pr list -R "$TARGET_REPO" --head "$BRANCH" --state all --json number,state,baseRefName \
    --jq '([.[] | select(.state == "OPEN")] + [.[] | select(.state == "MERGED")]) | .[0] | select(. != null) | "\(.number) \(.state) \(.baseRefName // "")"' \
    2>/dev/null || true)"
  if [ -n "$pr" ]; then
    PR_NUMBER="${pr%% *}"; rest="${pr#* }"; PR_BASE="${rest#* }"
    case "${rest%% *}" in OPEN) PR_STATE=open ;; MERGED) PR_STATE=merged ;; esac
  fi
fi

# Build plan — which plan the issue is filed into, from its `plan-<id>` label. /bp:build-plan-create
# and a planning run apply the label when they file a sprint and never retroactively, so an
# issue without one is on the main route by design (branch off main, PR to main) — even alongside
# a plan. Never inferred from git: a sprint branched while the plan branch still equalled main is
# indistinguishable from one branched off main. An open PR whose base is a plan branch is
# the read-side safety net (a label that was removed after the PR opened).
PLAN_ID=""; PLAN_BRANCH=""; PLAN_UNKNOWN=0
# --plan <id|none>: the caller already resolved the route (one query per fact — it isn't asked
# again). `none` is the main route.
if [ -n "$PLAN_OVERRIDE" ]; then
  case "$PLAN_OVERRIDE" in
    none)       PLAN_ID="" ;;
    *[!0-9]*|"") echo "stage.sh: --plan takes a plan id or none, got '$PLAN_OVERRIDE'" >&2; exit 2 ;;
    *)          PLAN_ID="$PLAN_OVERRIDE" ;;
  esac
  ISSUE_LOOKUP=0
else
  ISSUE_LOOKUP=1
fi
# A failed lookup — gh missing, unauthenticated, rate-limited, offline — must NOT read as "no
# label": that would silently route a plan sprint onto main. It reads as UNKNOWN, and every
# consumer stops on STAGE_PLAN_UNKNOWN=1 rather than guessing the route.
if [ "$ISSUE_LOOKUP" = 1 ] && [ -n "$ISSUE" ] && [ -n "${TARGET_REPO:-}" ]; then
  if ! command -v gh >/dev/null 2>&1; then
    PLAN_UNKNOWN=1; PLAN_LOOKUP_FAILED=1
  else
    gh_err="$(mktemp "${TMPDIR:-/tmp}/stage-gh.XXXXXX")"   # not `mktemp -t name`: BSD-only, and GNU mktemp dying here under set -e would silently empty every STAGE_* export
    if labels="$(gh issue view "$ISSUE" -R "$TARGET_REPO" --json labels --jq \
        '[.labels[]?.name | select(startswith("plan-")) | ltrimstr("plan-") | select(test("^[0-9]+$"))] | first // ""' \
        2>"$gh_err")"; then
      PLAN_ID="$labels"
    elif grep -qiE 'resolve to an issue' "$gh_err"; then   # gh's exact wording for a missing issue; a missing or unreadable REPO says 'resolve to a Repository' and must stay unknown
      PLAN_ID=""        # no such issue — a branch whose number isn't an issue. Main route; nothing is unknown.
    else
      PLAN_UNKNOWN=1; PLAN_LOOKUP_FAILED=1   # transport, auth or a rate limit — the route genuinely can't be read
    fi
    rm -f "$gh_err"
  fi
fi
if [ -z "$PLAN_ID" ] && [ "$PR_STATE" = open ]; then
  PLAN_ID="$(plan_branch_id "$PR_BASE")"   # <prefix><digits>-… only (plan-branch.sh) — never an ordinary branch
fi
if [ -n "$PLAN_ID" ]; then PLAN_UNKNOWN=0; fi   # a route read from the PR's base is a known route
# The plan branch is remote-only by design (/bp:build-plan-create pushes it from origin/main and
# /bp:issue-start refreshes it on a detached checkout), so only origin/ counts: a local plan branch
# left behind would satisfy the MISSING guard and then be a PR base GitHub rejects (#91). Deleted
# when /bp:build-plan-complete completes the plan → empty, and the base is main again.
if [ -n "$PLAN_ID" ]; then
  PLAN_BRANCH="$(plan_branch_ref "$WORKDIR" "$PLAN_ID" || true)"
fi
# A labelled issue whose plan branch is gone must not fall through to the main route silently —
# /bp:pr would merge an in-flight sprint into main. Consumers stop on it (a merged sprint is exempt:
# the branch is deleted at completion, and nothing is routed anywhere any more).
PLAN_MISSING=0
if [ -n "$PLAN_ID" ] && [ -z "$PLAN_BRANCH" ] && [ "$PR_STATE" != merged ]; then PLAN_MISSING=1; fi

# Base for "what's new on this branch": the plan branch when there is one, else main — as a
# REF, not a SHA, because the consumers differ: `rev-list BASE..HEAD` and `/code-review
# BASE...HEAD` want a ref, `gh pr create --base` wants the bare branch name (BASE_BRANCH), and
# the review doc records the merge-base SHA. origin/<branch> if present (a fetched tree), else
# the local branch, else origin/main. --base REF overrides both — the lane case of #74, a
# branch forked off another feature branch, is reviewed and PR'd against that branch — and a
# FRESH review doc's `base:` carries that override forward to /bp:pr and /bp:latest without the flag.
BASE_SOURCE=main; BASE_BRANCH=main
if [ -n "$PLAN_BRANCH" ]; then BASE_SOURCE=plan; BASE_BRANCH="$PLAN_BRANCH"
elif [ "$PR_STATE" = open ] && [ -n "$PR_BASE" ] && [ "$PR_BASE" != main ] \
     && g rev-parse --verify --quiet "refs/remotes/origin/$PR_BASE" >/dev/null 2>&1; then
  # No plan label, an open PR into another branch — a stacked branch. Measured against what its PR
  # targets, not the whole stack against main (#74).
  BASE_SOURCE=pr; BASE_BRANCH="$PR_BASE"
fi
if   g rev-parse --verify --quiet "refs/remotes/origin/$BASE_BRANCH" >/dev/null 2>&1; then BASE="origin/$BASE_BRANCH"
elif g rev-parse --verify --quiet "refs/heads/$BASE_BRANCH"          >/dev/null 2>&1; then BASE="$BASE_BRANCH"
else BASE="origin/main"
fi
if [ -n "$BASE_OVERRIDE" ]; then
  BASE_SOURCE=flag
elif [ "$REVIEW_FRESH" = 1 ]; then
  case "$REVIEW_BASE" in   # only a real origin/ branch becomes a PR target; a SHA or a local-only ref is a review-time measurement
    origin/*) g rev-parse --verify --quiet "refs/remotes/$REVIEW_BASE" >/dev/null 2>&1 && { BASE_OVERRIDE="$REVIEW_BASE"; BASE_SOURCE=review; } ;;
  esac
fi
if [ -n "$BASE_OVERRIDE" ]; then BASE="$BASE_OVERRIDE"; BASE_BRANCH="${BASE_OVERRIDE#origin/}"; fi
BASE_SHA="$(g rev-parse --verify --quiet "$BASE" 2>/dev/null || true)"
BASE_MOVED=0
if [ -n "$REVIEW_BASE_SHA" ] && [ -n "$BASE_SHA" ]; then
  case "$BASE_SHA" in "$REVIEW_BASE_SHA"*) ;; *) BASE_MOVED=1 ;; esac
fi
COMMITS=0; MERGE_BASE=""
if [ -n "$REF" ]; then
  COMMITS="$(g rev-list --count "$BASE..$REF" 2>/dev/null || echo 0)"
  MERGE_BASE="$(g merge-base "$BASE" "$REF" 2>/dev/null || true)"
fi

# Open feedback sub-issues (label `feedback`) — a before-code decision the team hasn't
# settled yet. CLOSED is the signal the conversation happened; open means it's still out.
# See processes/feedback-before-code.md. Never a hard gate — commands report, never block.
FEEDBACK_OPEN=0; FEEDBACK_LIST=""
if [ -n "$ISSUE" ] && [ -n "${TARGET_REPO:-}" ] && command -v gh >/dev/null 2>&1; then
  FEEDBACK_LIST="$(gh api "/repos/$TARGET_REPO/issues/$ISSUE/sub_issues" --jq \
    '[.[] | select(.state=="open") | select([.labels[]?.name] | index("feedback")) | .number] | map(tostring) | join(",")' \
    2>/dev/null || true)"
  [ -n "$FEEDBACK_LIST" ] && FEEDBACK_OPEN="$(printf '%s' "$FEEDBACK_LIST" | awk -F, '{print NF}')"
fi

# Furthest stage reached.
if   [ "$PR_STATE" = merged ]; then CURRENT=done
elif [ "$PR_STATE" = open ];   then CURRENT=pr
elif [ "$HAS_REVIEW" = 1 ] && [ "$REVIEW_FRESH" = 1 ]; then CURRENT=review
elif [ "${COMMITS:-0}" -gt 0 ]; then CURRENT=build
elif [ "$HAS_BRANCH" = 1 ];     then CURRENT=start
else CURRENT=define
fi

# Review gate: is there built work not covered by a current review?
GATE=proceed
if [ "${COMMITS:-0}" -gt 0 ] && { [ "$HAS_REVIEW" != 1 ] || [ "$REVIEW_FRESH" != 1 ]; }; then GATE=warn; fi

ROUTE_STOP=""
if [ "$PLAN_UNKNOWN" = 1 ]; then ROUTE_STOP="$(route_stop_unknown)"
elif [ "$PLAN_MISSING" = 1 ]; then
  ROUTE_STOP="#$ISSUE carries plan-$PLAN_ID but origin has no plan branch — if the plan is active, /bp:build-plan ${TARGET_NAME:-<project>} $PLAN_ID recreates it; if it is complete, remove the label and the issue runs on the main route."
fi

OUT="$(mktemp "${TMPDIR:-/tmp}/stage-out.XXXXXX")"
emit() { printf 'export %s=%q\n' "$1" "$2" >> "$OUT"; }
emit STAGE_BRANCH       "$BRANCH"
emit STAGE_ISSUE        "$ISSUE"
emit STAGE_HAS_BRANCH   "$HAS_BRANCH"
emit STAGE_COMMITS      "$COMMITS"
emit STAGE_PLAN_ID      "$PLAN_ID"
emit STAGE_PLAN_BRANCH  "$PLAN_BRANCH"
emit STAGE_PLAN_FOLDER  "$(plan_branch_folder "$PLAN_BRANCH")"
emit STAGE_PLAN_MISSING "$PLAN_MISSING"
emit STAGE_PLAN_UNKNOWN "$PLAN_UNKNOWN"
emit STAGE_BASE         "$BASE"
emit STAGE_BASE_BRANCH  "$BASE_BRANCH"
emit STAGE_BASE_SOURCE  "$BASE_SOURCE"
emit STAGE_BASE_SHA     "$BASE_SHA"
emit STAGE_REVIEW_BASE_SHA "$REVIEW_BASE_SHA"
emit STAGE_BASE_MOVED   "$BASE_MOVED"
emit STAGE_ROUTE_STOP   "$ROUTE_STOP"
emit STAGE_ROUTE_OK     "$([ -z "$ROUTE_STOP" ] && echo 1 || echo 0)"
emit STAGE_MERGE_BASE   "$MERGE_BASE"
emit STAGE_PLAN_DOC     "$PLAN_DOC"
emit STAGE_HAS_PLAN     "$HAS_PLAN"
emit STAGE_REVIEW_DOC   "$REVIEW_DOC"
emit STAGE_HAS_REVIEW   "$HAS_REVIEW"
emit STAGE_REVIEW_SHA   "$REVIEW_SHA"
emit STAGE_REVIEW_FRESH "$REVIEW_FRESH"
emit STAGE_REVIEW_BLOCKED "$REVIEW_BLOCKED"
emit STAGE_REVIEW_CLEAN  "$REVIEW_CLEAN"
emit STAGE_BROWSER_DOC   "$BROWSER_DOC"
emit STAGE_HAS_BROWSER   "$HAS_BROWSER"
emit STAGE_BROWSER_SHA   "$BROWSER_SHA"
emit STAGE_BROWSER_FRESH "$BROWSER_FRESH"
emit STAGE_PR_NUMBER    "$PR_NUMBER"
emit STAGE_PR_STATE     "$PR_STATE"
emit STAGE_FEEDBACK_OPEN "$FEEDBACK_OPEN"
emit STAGE_FEEDBACK_LIST "$FEEDBACK_LIST"
emit STAGE_CURRENT      "$CURRENT"
emit STAGE_GATE         "$GATE"
if [ -n "$CACHE" ]; then
  mkdir -p "$WORKDIR/tmp" && { printf '# key: %s\n' "$CACHE_KEY"; cat "$OUT"; } > "$CACHE_FILE.$$" && mv "$CACHE_FILE.$$" "$CACHE_FILE" || rm -f "$CACHE_FILE.$$"
fi
cat "$OUT"
EMITTED=1
