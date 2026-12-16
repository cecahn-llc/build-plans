# plan-branch.sh — sourced, never run. The one place a plan's branch is named, looked up or recognised.
#
#   . "$DIR/plan-branch.sh"
#   plan_branch_prefix                            → the project's prefix ($TARGET_PLAN_BRANCH_PREFIX, else plan/)
#   plan_branch_name <id> <slug>                  → <prefix><id>-<slug>
#   plan_branch_id <branch>                       → <id> when <branch> is <prefix><digits>-…, else nothing
#   plan_branch_folder <branch>                   → <id>-<slug> (the plan's docs folder), else nothing
#   plan_branch_ref <git-dir> <id>                → <prefix><id>-<slug>          (empty when origin has none)
#   plan_branch_ref <git-dir> <id> --keep-origin  → origin/<prefix><id>-<slug>   (a ref to start from)
#   plan_branch_recreate_check <repo> <branch>    → prints RECREATE_FROM=main, or REFUSE_AT=<sha> REFUSE_PR=<n>
#
# The prefix comes from the registry's `plan_branch_prefix` through target.sh, which validates it; `plan/`
# when unset, so a caller that never resolved a target (or a pack whose target.sh predates the setting)
# behaves exactly as before. Recognition always needs digits and a dash after the prefix: with a prefix like
# `feature--plan-`, an ordinary `feature--something` branch must never read as a plan.
#
# The plan branch is remote-only by design (/bp:build-plan-create pushes it, /bp:issue-start refreshes it on a
# detached checkout), so only refs/remotes/origin counts — a stale local plan branch must never satisfy a
# lookup. None of these fetch: callers fetch when they need the refs current. processes/build-plans.md §6.

plan_branch_prefix() { printf '%s\n' "${TARGET_PLAN_BRANCH_PREFIX:-plan/}"; }

plan_branch_name() {   # plan_branch_name <id> <slug>
  printf '%s%s-%s\n' "$(plan_branch_prefix)" "$1" "$2"
}

plan_branch_id() {     # plan_branch_id <branch> — the id, or nothing when it isn't a plan branch
  local p rest id
  p="$(plan_branch_prefix)"
  case "$1" in "$p"*) ;; *) return 0 ;; esac
  rest="${1#"$p"}"; id="${rest%%-*}"
  case "$id" in ''|*[!0-9]*) return 0 ;; esac
  [ "$rest" != "$id" ] || return 0      # digits with no dash after them: not <id>-<slug>
  printf '%s\n' "$id"
}

plan_branch_folder() { # plan_branch_folder <branch> — <id>-<slug>, or nothing
  [ -n "$(plan_branch_id "$1")" ] || return 0
  printf '%s\n' "${1#"$(plan_branch_prefix)"}"
}

plan_branch_ref() {   # plan_branch_ref <git-dir> <id> [--keep-origin]
  local ref
  ref="$(git -C "$1" for-each-ref --format='%(refname:short)' "refs/remotes/origin/$(plan_branch_prefix)$2-*" 2>/dev/null | head -1)"
  [ -n "$ref" ] || return 0
  if [ "${3:-}" = --keep-origin ]; then echo "$ref"; else echo "${ref#origin/}"; fi
}

# A plan branch gone from origin is recreated from main only when nothing ever merged into it — otherwise
# the sprints that merged there lived only on that branch, and main would silently drop them. The newest
# merge commit is where to recreate it by hand. Exit 2 when GitHub can't be asked (never guess "none").
plan_branch_recreate_check() {   # plan_branch_recreate_check <owner/repo> <plan branch>
  local hit
  hit="$(gh pr list -R "$1" --base "$2" --state merged --limit 100 --json number,mergeCommit,mergedAt \
           --jq 'sort_by(.mergedAt) | last // empty | "\(.number) \(.mergeCommit.oid)"' 2>/dev/null)" || return 2
  if [ -z "$hit" ]; then echo "RECREATE_FROM=main"
  else echo "REFUSE_PR=${hit%% *} REFUSE_AT=${hit#* }"; fi
}
