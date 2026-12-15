#!/usr/bin/env bash
# A build plan's own preview environment — a Worker and a D1 database named for the plan, created when
# the plan opens and deleted when it completes. The decision is plan 1's plan-environments ADR; the
# contract is processes/build-plans.md §8 and processes/unattended-runs.md §2.
#
#   plan-env.sh <project> <plan-id> name     # the names and URL, no cloud call
#   plan-env.sh <project> <plan-id> check    # the token: active, and it sees exactly the registry's account
#   plan-env.sh <project> <plan-id> ensure   # create the database if missing, apply every migration, seed a new one
#   plan-env.sh <project> <plan-id> seed     # run the project's seed again (after a failed first seed)
#   plan-env.sh <project> <plan-id> status   # whether the database and the Worker exist
#   plan-env.sh <project> <plan-id> destroy  # delete the plan's Worker and database — those two names, nothing else
#
# Prints KEY=value lines to eval: PLAN_ENV (none | cloudflare-d1), PLAN_ENV_NAME, PLAN_ENV_URL, and per
# verb PLAN_ENV_DB / PLAN_ENV_WORKER (present | absent), PLAN_ENV_CREATED, PLAN_ENV_SEEDED,
# PLAN_ENV_DELETED_DB / PLAN_ENV_DELETED_WORKER (0 | 1), PLAN_ENV_MIGRATIONS_FROM (the git ref the migrations
# were read from). The seed command runs in a clean export of that ref, with PLAN_ENV_DB, PLAN_ENV_CONFIG,
# PLAN_ENV_REF, and PLAN_ENV_CHECKOUT (the project checkout, for its node_modules / tools).
#
# A project opts in with a registry `environments` block:
#   { "kind": "cloudflare-d1", "account_id": "<id>", "url": "https://{name}.<sub>.workers.dev",
#     "migrations_dir": "migrations", "seed": "<command>" | null, "protect": ["<name>", ...],
#     "token_env": "CLOUDFLARE_PLAN_ENV_TOKEN" }
# No block → PLAN_ENV=none for every verb, and nothing is created or deleted. Previews also have to be
# switched on for the machine (config.sh `capabilities.previews: cloudflare`); off → PLAN_ENV=none for
# every verb but `destroy`, so a plan opened while they were on is still torn down at completion.
#
# The names are the contract: `<project>-plan-<id>` for the Worker and the database, the URL from the
# block's template. Database ids are looked up by name, never stored. The Worker is born at the plan
# branch's first deploy (the project's CI); `ensure` doesn't create it.
#
# Teardown deletes only those two exact names. It refuses a name in `protect` (the project's own name is
# always in it), or anything not shaped `<name>-plan-<digits>` — the token can delete anything on the account, so
# this check is the guard (the ADR's "what we gave up").
#
# The token is read from the variable `token_env` names: the environment first, else the env file
# (config `plans.env_file`; no default — plan previews are optional, and a machine that uses them names
# the file). It's never printed.
#
# Exit codes: 0 ok (including PLAN_ENV=none), 1 a cloud call or the token check failed, 2 usage.
# Test seams: CC_CF_API (API base URL), CC_WRANGLER (the wrangler command), CC_REGISTRY, CC_PLAN_ENV_FILE, CC_PREVIEWS.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$DIR/plan-branch.sh"
. "$DIR/cc-home.sh"
CC_HOME="$(cc_home "$DIR")"   # a checkout, the pack, or a sprint's .bin/ copy — not always two levels up

usage() { sed -n '6,11p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
die()   { echo "plan-env: $1" >&2; exit "${2:-1}"; }

[ $# -eq 3 ] || usage
PROJECT="$1" PLAN_ID="$2" CMD="$3"
case "$PLAN_ID" in ''|*[!0-9]*) die "plan id must be a number, got '$PLAN_ID'" 2 ;; esac
case "$CMD" in name|url|check|ensure|seed|status|destroy) ;; *) usage ;; esac

ENV_REGISTRY="${CC_REGISTRY:-}" ENV_FILE_OVERRIDE="${CC_PLAN_ENV_FILE:-}" ENV_PREVIEWS="${CC_PREVIEWS:-}"   # explicit env values win over the config file
eval "$("$DIR/config.sh" 2>/dev/null || true)"
REGISTRY="${ENV_REGISTRY:-${CC_REGISTRY:-}}"
[ -n "$REGISTRY" ] || REGISTRY="${CC_HOME:+$CC_HOME/registry.json}"
[ -n "$REGISTRY" ] || die "no registry — set registry in cc.config.json" 2
ENV_FILE="${ENV_FILE_OVERRIDE:-${CC_PLAN_ENV_FILE:-}}"   # optional: the token may already be in the environment
API="${CC_CF_API:-https://api.cloudflare.com/client/v4}"
WRANGLER="${CC_WRANGLER:-npx --yes wrangler}"

jq -e --arg p "$PROJECT" 'has($p)' "$REGISTRY" >/dev/null 2>&1 || die "unknown project '$PROJECT'" 2
BLOCK="$(jq -c --arg p "$PROJECT" '.[$p].environments // empty' "$REGISTRY")"
if [ -z "$BLOCK" ] || [ "$BLOCK" = null ]; then echo "PLAN_ENV=none"; exit 0; fi
PREVIEWS="${ENV_PREVIEWS:-${CC_PREVIEWS:-none}}"
if [ "$PREVIEWS" != cloudflare ] && [ "$CMD" != destroy ]; then echo "PLAN_ENV=none"; exit 0; fi

b() { jq -r "$1 // empty" <<<"$BLOCK"; }
KIND="$(b .kind)"
[ "$KIND" = cloudflare-d1 ] || die "$PROJECT's environments block has kind '$KIND' — only cloudflare-d1 is built" 2
ACCOUNT="$(b .account_id)"; URL_TMPL="$(b .url)"; MIG_DIR="$(b .migrations_dir)"; SEED="$(b .seed)"
TOKEN_ENV="$(b .token_env)"; TOKEN_ENV="${TOKEN_ENV:-CLOUDFLARE_PLAN_ENV_TOKEN}"
[ -n "$ACCOUNT" ] && [ -n "$URL_TMPL" ] || die "$PROJECT's environments block needs account_id and url" 2
PROJ_PATH="$(jq -r --arg p "$PROJECT" '.[$p].path // empty' "$REGISTRY")"
# The plan branch's prefix (plan-branch.sh) — read here rather than through target.sh, like the rest of
# this block; the registry value is validated by target.sh wherever a command resolves the target.
TARGET_PLAN_BRANCH_PREFIX="$(jq -r --arg p "$PROJECT" '.[$p].plan_branch_prefix // "plan/"' "$REGISTRY")"

NAME="$PROJECT-plan-$PLAN_ID"
URL="${URL_TMPL//\{name\}/$NAME}"

out() { printf '%s=%q\n' "$1" "$2"; }
names() { out PLAN_ENV "$KIND"; out PLAN_ENV_NAME "$NAME"; out PLAN_ENV_URL "$URL"; }

case "$CMD" in name|url) names; exit 0 ;; esac

# ── The guard: is this a name the plan owns? ─────────────────────────────────────────────────────────
owned() {   # two checks: the shape, and the block's protect list (the project's own name is always protected)
  [[ "$NAME" =~ ^[a-z0-9][a-z0-9-]*-plan-[0-9]+$ ]] || return 1
  jq -e --arg n "$NAME" --arg p "$PROJECT" '((.protect // []) + [$p]) | index($n) | not' <<<"$BLOCK" >/dev/null || return 1
}
owned || die "refusing: '$NAME' is protected or isn't a plan's own name — nothing created or deleted" 1

# ── The token ────────────────────────────────────────────────────────────────────────────────────────
TOKEN="${!TOKEN_ENV:-}"
if [ -z "$TOKEN" ] && [ -f "$ENV_FILE" ]; then
  TOKEN="$(sed -n "s/^[[:space:]]*\(export[[:space:]]\{1,\}\)\{0,1\}$TOKEN_ENV=//p" "$ENV_FILE" | tail -1)"
  TOKEN="${TOKEN%\"}"; TOKEN="${TOKEN#\"}"; TOKEN="${TOKEN%\'}"; TOKEN="${TOKEN#\'}"
fi
[ -n "$TOKEN" ] || die "no Cloudflare token: set $TOKEN_ENV (and ${TOKEN_ENV}_NAME) in $ENV_FILE — D1 Edit and Workers Scripts Edit on account $ACCOUNT only"

# cf <METHOD> <path> [json] — prints the response body; fails unless the API says success
cf() {
  local body rc=0
  # The token goes in through a file descriptor, never argv, so it never shows in `ps`; and every call is
  # bounded — init and plan open wait on this while a person watches.
  body="$(curl -sS --connect-timeout 10 --max-time 60 -X "$1" -H @<(printf 'Authorization: Bearer %s\n' "$TOKEN") \
          -H 'Content-Type: application/json' ${3:+--data "$3"} "$API$2")" || rc=$?
  [ "$rc" = 0 ] || { echo "plan-env: $1 $2 failed (curl $rc)" >&2; return 1; }
  jq -e '.success == true' <<<"$body" >/dev/null 2>&1 \
    || { echo "plan-env: $1 $2 failed: $(jq -c '.errors // .' <<<"$body" 2>/dev/null || echo "$body")" >&2; return 1; }
  printf '%s' "$body"
}

check() {
  local v accts
  v="$(cf GET /user/tokens/verify 2>/dev/null || cf GET "/accounts/$ACCOUNT/tokens/verify")" \
    || die "the token in $TOKEN_ENV doesn't verify"
  [ "$(jq -r '.result.status' <<<"$v")" = active ] || die "the token in $TOKEN_ENV isn't active"
  accts="$(cf GET '/accounts?per_page=50')" || die "the token can't list its accounts"
  [ "$(jq -c '[.result[].id] | sort' <<<"$accts")" = "[\"$ACCOUNT\"]" ] \
    || die "the token sees $(jq -r '[.result[].id] | join(", ")' <<<"$accts") — it must see account $ACCOUNT and nothing else"
  [ "${1:-}" = full ] || return 0   # the other verbs list D1 and Workers themselves straight after
  cf GET "/accounts/$ACCOUNT/d1/database?per_page=1" >/dev/null || die "the token can't reach D1 on $ACCOUNT"
  cf GET "/accounts/$ACCOUNT/workers/scripts" >/dev/null || die "the token can't reach Workers on $ACCOUNT"
}

db_id() {   # the database's id, by exact name (the API's name filter is a substring match)
  local r; r="$(cf GET "/accounts/$ACCOUNT/d1/database?name=$NAME&per_page=100")" || return 1
  jq -r --arg n "$NAME" '[.result[] | select(.name == $n) | .uuid] | first // empty' <<<"$r"
}
worker_exists() {
  local r; r="$(cf GET "/accounts/$ACCOUNT/workers/scripts")" || return 2
  jq -e --arg n "$NAME" 'any(.result[]; .id == $n)' <<<"$r" >/dev/null
}

CFG_DIR="" CFG="" SRC_REF=""
cleanup() { [ -z "$CFG_DIR" ] || rm -rf "$CFG_DIR"; }
trap cleanup EXIT
# The migrations come from a git ref, never the checkout as it stands: every plan of a project shares one
# primary checkout, which may be on another plan's sprint branch with migrations this plan must never get
# (they can't be undone on a remote database). The ref is this plan's branch on origin, else origin/main —
# which is what a plan branch is cut from at open.
migrations_ref() {
  git -C "$PROJ_PATH" fetch origin --quiet 2>/dev/null || true
  SRC_REF="$(plan_branch_ref "$PROJ_PATH" "$PLAN_ID" --keep-origin)"
  [ -n "$SRC_REF" ] || SRC_REF=origin/main
  git -C "$PROJ_PATH" rev-parse --verify --quiet "$SRC_REF^{commit}" >/dev/null || die "no $SRC_REF in $PROJ_PATH — can't read the migrations"
}
write_config() {   # sets CFG — a wrangler config for this plan's database, never the project's checked-in one
  local mig="${MIG_DIR:-migrations}"
  CFG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/plan-env.XXXXXX")"; mkdir -p "$CFG_DIR/src"
  migrations_ref
  git -C "$PROJ_PATH" archive "$SRC_REF" -- "$mig" | tar -x -C "$CFG_DIR/src" \
    || die "couldn't read $mig at $SRC_REF"
  [ -d "$CFG_DIR/src/$mig" ] || die "$SRC_REF has no $mig/"
  jq -n --arg n "$NAME" --arg a "$ACCOUNT" --arg id "$1" --arg m "$CFG_DIR/src/$mig" '{
    name: $n, account_id: $a, compatibility_date: "2026-10-01",
    d1_databases: [{binding: "DB", database_name: $n, database_id: $id, migrations_dir: $m}]}' > "$CFG_DIR/wrangler.json"
  CFG="$CFG_DIR/wrangler.json"
}
in_project() {   # in_project <cmd...> — in the project's checkout, with the plan's database and the token
  ( cd "$PROJ_PATH" && CI=1 CLOUDFLARE_API_TOKEN="$TOKEN" CLOUDFLARE_ACCOUNT_ID="$ACCOUNT" \
      PLAN_ENV_DB="$NAME" PLAN_ENV_CONFIG="$CFG" PLAN_ENV_REF="$SRC_REF" "$@" )
}
seed() {   # from a clean export of the same ref as the migrations — never the shared checkout's fixtures
  [ -n "$SEED" ] || { out PLAN_ENV_SEEDED none; return 0; }
  mkdir -p "$CFG_DIR/tree" && git -C "$PROJ_PATH" archive "$SRC_REF" | tar -x -C "$CFG_DIR/tree" \
    || die "couldn't export $SRC_REF for the seed"
  ( cd "$CFG_DIR/tree" && CI=1 CLOUDFLARE_API_TOKEN="$TOKEN" CLOUDFLARE_ACCOUNT_ID="$ACCOUNT" PLAN_ENV_DB="$NAME" \
      PLAN_ENV_CONFIG="$CFG" PLAN_ENV_REF="$SRC_REF" PLAN_ENV_CHECKOUT="$PROJ_PATH" bash -c "$SEED" ) >&2 \
    || die "the seed failed — the database exists with its migrations; fix it, then: plan-env.sh $PROJECT $PLAN_ID seed"
  out PLAN_ENV_SEEDED 1
}

case "$CMD" in
  check)
    check full; names; out PLAN_ENV_TOKEN ok ;;

  status)
    check
    names
    ID="$(db_id)" || die "couldn't look up database $NAME"
    [ -n "$ID" ] && out PLAN_ENV_DB present || out PLAN_ENV_DB absent
    if worker_exists; then out PLAN_ENV_WORKER present; elif [ $? = 2 ]; then die "couldn't list Workers"; else out PLAN_ENV_WORKER absent; fi ;;

  ensure)
    [ -n "$PROJ_PATH" ] && [ -d "$PROJ_PATH" ] || die "$PROJECT's checkout isn't at '$PROJ_PATH' — the migrations live there"
    check
    CREATED=0
    ID="$(db_id)" || die "couldn't look up database $NAME"
    if [ -z "$ID" ]; then
      R="$(cf POST "/accounts/$ACCOUNT/d1/database" "$(jq -nc --arg n "$NAME" '{name: $n}')")" || die "couldn't create database $NAME"
      ID="$(jq -r '.result.uuid' <<<"$R")"; CREATED=1
    fi
    write_config "$ID"
    # shellcheck disable=SC2086  # WRANGLER is a command line, e.g. "npx --yes wrangler"
    in_project $WRANGLER d1 migrations apply "$NAME" --remote --config "$CFG" >&2 \
      || die "migrations failed on $NAME — the database exists; run ensure again once they're fixed$([ "$CREATED" = 1 ] && [ -n "$SEED" ] && printf ', then plan-env.sh %s %s seed (a rerun finds the database and seeds nothing)' "$PROJECT" "$PLAN_ID")"
    names; out PLAN_ENV_DB present; out PLAN_ENV_CREATED "$CREATED"; out PLAN_ENV_MIGRATIONS_FROM "$SRC_REF"
    if [ "$CREATED" = 1 ]; then seed; else out PLAN_ENV_SEEDED skipped; fi   # fixtures go into a new database once
    if worker_exists; then out PLAN_ENV_WORKER present; elif [ $? = 2 ]; then out PLAN_ENV_WORKER unknown; else out PLAN_ENV_WORKER absent; fi ;;

  seed)
    [ -n "$PROJ_PATH" ] && [ -d "$PROJ_PATH" ] || die "$PROJECT's checkout isn't at '$PROJ_PATH'"
    check
    ID="$(db_id)"; [ -n "$ID" ] || die "no database $NAME — run ensure first"
    write_config "$ID"
    names; seed ;;

  destroy)
    check
    names
    DW=0 DD=0
    if worker_exists; then
      cf DELETE "/accounts/$ACCOUNT/workers/scripts/$NAME?force=true" >/dev/null || die "couldn't delete Worker $NAME"
      DW=1
    elif [ $? = 2 ]; then die "couldn't list Workers — nothing deleted"
    fi
    ID="$(db_id)" || die "couldn't look up database $NAME"
    if [ -n "$ID" ]; then
      cf DELETE "/accounts/$ACCOUNT/d1/database/$ID" >/dev/null || die "couldn't delete database $NAME (the Worker is $([ $DW = 1 ] && echo deleted || echo absent))"
      DD=1
    fi
    out PLAN_ENV_DELETED_WORKER "$DW"; out PLAN_ENV_DELETED_DB "$DD" ;;
esac
