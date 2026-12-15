#!/usr/bin/env bash
# The per-plan merge lock — the one implementation. Anything that moves a plan branch takes it: a sprint's
# self-merge (plan-merge.sh), a lane's fork refreshing the plan branch (plan-execute.sh), and /bp:issue-start's
# plan-route refresh push. A push inside another's check-then-merge window would put code under a review
# that never saw it (#110; plan 1's lanes ADR).
#
#   . scripts/lib/plan-lock.sh
#   plan_lock_take <workdir> <plan-id> <wait-seconds> <label> || …   # 0 held · 1 timed out · 2 not a repo
#   plan_lock_owner                                                # "<pid> <label>" of whoever holds it
#   plan_lock_release
#
#   scripts/lib/plan-lock.sh <workdir> <plan-id> -- <command…>      # hold it around one command
#
# The lock is a directory in the repo's git common dir, so every worktree of the repo on this machine —
# where a plan's lanes run — shares it. A holder whose pid is gone is stale and reclaimed; so is a lock
# with no owner written after a minute. The CLI waits CC_MERGE_WAIT seconds (default 600) and exits 75
# (EX_TEMPFAIL) when it can't get the lock, else with the command's own exit code.

PLAN_LOCK="" PLAN_LOCK_MINE=0

plan_lock_take() {
  local wd="$1" id="$2" wait="${3:-600}" label="${4:-?}" deadline pid gd
  gd="$(git -C "$wd" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 2
  PLAN_LOCK="$gd/cc-plan-$id-merge.lock"
  deadline=$(( $(date +%s) + wait ))
  while :; do
    if mkdir "$PLAN_LOCK" 2>/dev/null; then echo "$$ $label" > "$PLAN_LOCK/owner"; PLAN_LOCK_MINE=1; return 0; fi
    pid="$(cut -d' ' -f1 "$PLAN_LOCK/owner" 2>/dev/null || true)"
    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
      # Reclaim only the lock judged stale — another reclaimer may have replaced it meanwhile.
      [ "$(cut -d' ' -f1 "$PLAN_LOCK/owner" 2>/dev/null || true)" = "$pid" ] && rm -rf "$PLAN_LOCK"
      continue
    fi
    if [ -z "$pid" ] && [ -n "$(find "$PLAN_LOCK" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then rm -rf "$PLAN_LOCK"; continue; fi
    [ "$(date +%s)" -lt "$deadline" ] || return 1
    sleep 1
  done
}
plan_lock_owner()   { cat "$PLAN_LOCK/owner" 2>/dev/null || echo '?'; }
plan_lock_release() { [ "$PLAN_LOCK_MINE" = 1 ] && rm -rf "$PLAN_LOCK"; PLAN_LOCK_MINE=0; return 0; }

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -uo pipefail
  [ $# -ge 4 ] && [ "$3" = -- ] || { echo "usage: plan-lock.sh <workdir> <plan-id> -- <command…>" >&2; exit 2; }
  WD="$1" ID="$2"; shift 3
  plan_lock_take "$WD" "$ID" "${CC_MERGE_WAIT:-600}" "$1"; rc=$?
  [ "$rc" = 0 ] || { echo "plan-lock: plan $ID's branch is being merged or refreshed ($(plan_lock_owner)) — try again shortly" >&2; exit 75; }
  trap plan_lock_release EXIT
  "$@"
fi
