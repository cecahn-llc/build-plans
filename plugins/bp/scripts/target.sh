#!/usr/bin/env bash
# Resolve a target project from registry.json.
#
#   eval "$(scripts/lib/target.sh [NAME])"   # export TARGET_* for NAME, or for the repo containing $PWD
#   scripts/lib/target.sh --list             # list registered project names (one per line)
#   scripts/lib/target.sh --json NAME        # print the raw registry entry
#
# Exports: TARGET_NAME TARGET_PATH TARGET_REPO TARGET_PROFILE
#          TARGET_WORKTREE_PARENT TARGET_SYMLINKS TARGET_MEMORY_SLUG
#          TARGET_DOCS_{HOME,BACKEND,ORG,PATH,SERVER}
#          TARGET_DEMO TARGET_PLAN_BRANCH_PREFIX
#          TARGET_MIGRATIONS_{DIR,APPLY,STATUS,SCOPE,NOTE}
# Null registry values become empty strings. Exit 2 = no/unknown target; exit 1 = a registry it
# can't read or a value it refuses (a bad plan_branch_prefix) — the route is unknown, never main.
set -euo pipefail

CC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)"
REGISTRY="${CC_REGISTRY:-$CC_ROOT/registry.json}"
[ -f "$REGISTRY" ] || { echo "registry not found: $REGISTRY" >&2; exit 1; }

names() { jq -r 'keys | join(", ")' "$REGISTRY"; }

case "${1:-}" in
  --list|-l) jq -r 'keys[]' "$REGISTRY"; exit 0 ;;
  --json)
    jq -e --arg n "${2:-}" '.[$n]' "$REGISTRY" >/dev/null 2>&1 \
      || { echo "unknown project: ${2:-} (have: $(names))" >&2; exit 2; }
    jq --arg n "${2:-}" '.[$n]' "$REGISTRY"; exit 0 ;;
esac

name="${1:-}"
if [ -z "$name" ]; then
  # no name given: match $PWD to a registry entry — by its repo path OR its
  # worktree_parent (so running inside a worktree resolves the right project).
  name="$(jq -r --arg pwd "$PWD/" '
    [ to_entries[] | select(
        ((.value.path + "/") as $p | $pwd | startswith($p))
        or (.value.worktree_parent as $wp | ($wp != null) and ($pwd | startswith($wp + "/")))
      ) ]
    | sort_by(.value.path | length) | last | .key? // empty' "$REGISTRY")"
  if [ -z "$name" ]; then
    echo "no target given and \$PWD is not inside a registered repo (have: $(names))" >&2
    exit 2
  fi
fi

entry="$(jq -e --arg n "$name" '.[$n]' "$REGISTRY" 2>/dev/null)" \
  || { echo "unknown project: $name (have: $(names))" >&2; exit 2; }

field() { printf '%s' "$entry" | jq -r "$1 // \"\""; }
printf 'export TARGET_NAME=%q\n'            "$name"
printf 'export TARGET_PATH=%q\n'            "$(field .path)"
printf 'export TARGET_REPO=%q\n'            "$(field .repo)"
printf 'export TARGET_PROFILE=%q\n'         "$(field .profile)"
printf 'export TARGET_WORKTREE_PARENT=%q\n' "$(field .worktree_parent)"
printf 'export TARGET_MEMORY_SLUG=%q\n'     "$(field .memory_slug)"
# ── docs home ────────────────────────────────────────────────────────────────
# `docs_home` is either an absolute filesystem path (a vault folder) or a
# `docs://<org>/<collection-path>` URI (the docs service). Resolve it ONCE here,
# so no command ever parses the URI or decides where docs live: they branch on
# TARGET_DOCS_BACKEND and address the service named by TARGET_DOCS_SERVER.
#
# One MCP server entry per org is the app's deliberate design — the org comes
# from that entry's DOCS_ORG and there is no call-time selector — so the org
# fixes the entry name, and with it the `mcp__<server>__*` tool namespace.
# One org may keep an older, unprefixed entry name (see the case below), which is
# why this is a lookup and not string concatenation.
#
# A repo whose docs live on disk resolves to backend `fs` and the old
# filesystem route still runs. That is what keeps this working for anyone
# without a docs service, and it is why commands must never hardcode either.
docs_home="$(field .docs_home)"
case "$docs_home" in
  docs://*)
    docs_rest="${docs_home#docs://}"
    docs_org="${docs_rest%%/*}"
    docs_path="${docs_rest#*/}"
    [ "$docs_path" = "$docs_rest" ] && docs_path=''   # `docs://org` with no path
    docs_backend=mcp
    case "$docs_org" in
      *)      docs_server="docs-$docs_org" ;;
    esac
    ;;
  *)
    docs_backend=fs; docs_org=''; docs_path=''; docs_server=''
    # Silence here is the old bug: `field` turns a missing key into an empty
    # string, every consumer interpolates `$TARGET_DOCS_HOME` into prose without
    # checking, and the model is told to read the docs under `` — so it reads
    # nothing and says nothing. Warn on stderr, which `eval` does not swallow.
    [ -n "$docs_home" ] || echo "target.sh: $name has no docs_home — doc steps will find nothing" >&2
    ;;
esac
printf 'export TARGET_DOCS_HOME=%q\n'       "$docs_home"
printf 'export TARGET_DOCS_BACKEND=%q\n'    "$docs_backend"
printf 'export TARGET_DOCS_ORG=%q\n'        "$docs_org"
printf 'export TARGET_DOCS_PATH=%q\n'       "$docs_path"
printf 'export TARGET_DOCS_SERVER=%q\n'     "$docs_server"
# required|none — does this repo have a user-visible surface worth demoing in a PR? Profile
# doesn't predict it (two repos on one profile can differ), so it's per-repo. Absent
# defaults to "none": a missing field must not silently start gating PRs in a repo nobody
# classified. /pr asks once and writes it back.
printf 'export TARGET_DEMO=%q\n'            "$(printf '%s' "$entry" | jq -r '.demo // "none"')"
# plan_branch_prefix: what every build plan's branch is named after — `<prefix><id>-<slug>`. Absent =
# `plan/`, today's name, so a repo that never sets it behaves exactly as before. A repo whose own CI keys
# on a branch convention (feature environments that deploy only `feature--*`) sets e.g. `feature--plan-`.
# It is a PREFIX, never a free-form name: the plan id is read straight after it, and a plan branch is
# only ever recognised as `<prefix><digits>-…` (scripts/lib/plan-branch.sh). It goes into git ref globs,
# a sed regex and a GitHub branch filter, so anything but a plain ref-safe string is refused here, loudly.
plan_prefix="$(printf '%s' "$entry" | jq -r '.plan_branch_prefix // "plan/"')"
if ! printf '%s' "$plan_prefix" | grep -qE '^[A-Za-z0-9][A-Za-z0-9._/-]*[-/]$' \
   || printf '%s' "$plan_prefix" | grep -qE '\.\.|//|\.$|/\.|\.lock(/|$)' \
   || ! printf '%s' "$plan_prefix" | grep -q 'plan'; then   # the marker: `feature--` alone would read an ordinary feature--593-foo as plan 593
  echo "target.sh: $name has plan_branch_prefix '$plan_prefix' — it must be letters, digits, '.', '_', '-' or '/', start with a letter or digit, contain 'plan', and end in '/' or '-' (e.g. 'plan/', 'feature--plan-')" >&2
  exit 1   # not 2: 2 means unregistered, and stage.sh would route a registered repo's sprints to main (#91)
fi
printf 'export TARGET_PLAN_BRANCH_PREFIX=%q\n' "$plan_prefix"
printf 'export TARGET_SYMLINKS=%q\n'        "$(printf '%s' "$entry" | jq -r '(.worktree_symlinks // []) | join(" ")')"
# migrations: how this repo's DEV database gets caught up with the code that just
# arrived. git syncs code, never the database, so every sync command probes this
# (scripts/lib/migrations.sh). Absent/null = no database; the probe then stays
# silent, which is what keeps /latest on a doc repo as quiet as it is today. The
# runners differ per repo in every dimension (drizzle / ecto / wrangler d1), so
# nothing here is derivable from the profile — same reasoning as `demo`.
#   dir    migrations directory, repo-relative — the git signal
#   apply  the DEV apply command, run in the work tree. Never a production one:
#          this command exists to fix dev boxes and must never reach prod.
#   status optional non-mutating probe — ground truth read from the database
#   scope  repo (one dev DB for every work tree) | worktree (its own local DB file)
#   note   per-repo gotcha surfaced verbatim before the user says yes
mig() { printf '%s' "$entry" | jq -r "(.migrations // {}) | ${1} // \"\""; }
printf 'export TARGET_MIGRATIONS_DIR=%q\n'    "$(mig .dir)"
printf 'export TARGET_MIGRATIONS_APPLY=%q\n'  "$(mig .apply)"
printf 'export TARGET_MIGRATIONS_STATUS=%q\n' "$(mig .status)"
printf 'export TARGET_MIGRATIONS_SCOPE=%q\n'  "$(printf '%s' "$entry" | jq -r '(.migrations // {}) | .scope // "repo"')"
printf 'export TARGET_MIGRATIONS_NOTE=%q\n'   "$(mig .note)"
