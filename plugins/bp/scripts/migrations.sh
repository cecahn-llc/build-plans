#!/usr/bin/env bash
# Dev-database migration probe for the sync commands (/bp:latest, /bp:worktree-start, /bp:issue-start).
#
#   scripts/lib/migrations.sh check  <workdir> [before-ref]   # report; never mutates a database
#   scripts/lib/migrations.sh record <workdir>                # stamp the marker AFTER a successful apply
#
# WHY THIS EXISTS
# git moves code between machines; it does not move the database. Every command
# that brings origin into a work tree (/bp:latest, /bp:worktree-start, /pr-test,
# /bp:issue-start, /bp:pr) can therefore leave the dev DB behind a teammate's schema —
# which is exactly how dev boxes drift for weeks without anyone noticing. This is
# the one probe all of those call, so the answer is identical wherever you ask.
#
# It reports. It never applies — the apply is always an explicit human yes, run by
# the command that called this. Migrations mutate a database; that is not a step
# to take on someone's behalf because they happened to run /bp:latest.
#
# THREE SIGNALS, because any one alone misses real drift:
#   ARRIVED     migration files that landed in THIS sync (before-ref..HEAD).
#               Names the teammate's files. Needs no database. This is the signal
#               people *think* they want — and it is the one that misses the
#               accumulated case entirely.
#   UNAPPLIED   everything since the last apply this tooling recorded. This is the
#               one that catches "I pulled ten times and never migrated." No
#               marker yet (first run, fresh worktree) is reported as UNKNOWN, not
#               as clean — guessing "probably fine" is how the drift started.
#   BRANCH-ONLY pending files that are NOT on origin/main, i.e. migrations this
#               branch invented. On a repo whose work trees share one dev DB
#               (scope=repo) applying those mutates the database every other work
#               tree is using. Worth saying out loud before the yes.
# Plus the repo's own `status` command when the registry defines one — ground
# truth read from the database itself, which beats all three inferences.
#
# MARKER SCOPE (registry `migrations.scope`) decides where the record lives:
#   repo       one dev DB serves every work tree (a Postgres/Neon URL in the
#              symlinked .env) → marker in the git COMMON dir, shared by all of
#              them. Applying in a worktree correctly marks the primary current.
#   worktree   each work tree has its own DB file (Cloudflare D1's local
#              .wrangler/state, sqlite on disk) → marker in THIS work tree's git
#              dir. A fresh worktree then correctly reports "no baseline, apply
#              everything" instead of inheriting the primary's record and claiming
#              a database that does not exist yet is up to date.
#
# Exit: 0 nothing to do · 10 something to apply (or baseline unknown) · 2 misuse.
# Exit 0 is also the answer for a repo with no `migrations` entry — no database,
# nothing to say, and /bp:latest on such a repo must stay as quiet as it is today.
set -uo pipefail

# Resolve target.sh as a SIBLING, not from a repo root. Globally that is
# scripts/lib/; an installed plugin flattens the same files into scripts/. Sibling
# lookup is correct in both, which is what lets this script ship to a plugin
# verbatim instead of becoming a second parallel implementation to hand-maintain.
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"

usage() {
  echo "usage: migrations.sh check <workdir> [before-ref]"
  echo "       migrations.sh record <workdir>"
}

CMD="${1:-}"; WORKDIR="${2:-}"; BEFORE="${3:-}"
[ -n "$CMD" ] && [ -n "$WORKDIR" ] || { usage >&2; exit 2; }
[ -d "$WORKDIR" ] || { echo "migrations: no such directory: $WORKDIR" >&2; exit 2; }
git -C "$WORKDIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || { echo "migrations: not a git work tree: $WORKDIR" >&2; exit 2; }

# Resolve the registry entry for whichever project owns $WORKDIR. target.sh
# matches a worktree to its project via worktree_parent, so this works from a
# linked worktree as well as the primary checkout. An unregistered tree is not an
# error — it just has nothing configured, so say nothing.
TGT="$(cd "$WORKDIR" && "$SELF_DIR/target.sh" 2>/dev/null)" || exit 0
eval "$TGT"

DIR="${TARGET_MIGRATIONS_DIR:-}"
[ -n "$DIR" ] || exit 0                       # no database in this repo — silence
APPLY="${TARGET_MIGRATIONS_APPLY:-}"
STATUS="${TARGET_MIGRATIONS_STATUS:-}"
NOTE="${TARGET_MIGRATIONS_NOTE:-}"
SCOPE="${TARGET_MIGRATIONS_SCOPE:-repo}"

# --- marker location -------------------------------------------------------
# --path-format=absolute so the marker path is usable no matter what directory
# we resolve it from (git otherwise hands back a bare ".git" for the primary).
if [ "$SCOPE" = "worktree" ]; then
  GITDIR="$(git -C "$WORKDIR" rev-parse --path-format=absolute --git-dir 2>/dev/null)"
else
  GITDIR="$(git -C "$WORKDIR" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
fi
[ -n "$GITDIR" ] || { echo "migrations: could not locate the git dir for $WORKDIR" >&2; exit 2; }
MARKER="$GITDIR/cc-migrations-applied"

# Tree hash of the migrations directory at a given rev. Empty when the directory
# does not exist there — a legitimate state (some repos delete migration files once
# they have run in production), not a failure.
# $DIR is usually a directory, but may be a single file (a data-steps
# manifest) — either way its object id changes exactly when its contents do.
tree_of() { git -C "$WORKDIR" rev-parse -q --verify "$1:$DIR" 2>/dev/null; }
CUR_TREE="$(tree_of HEAD)"
CUR_COMMIT="$(git -C "$WORKDIR" rev-parse HEAD 2>/dev/null)"

m_get() { [ -f "$MARKER" ] && sed -n "s/^$1=//p" "$MARKER" | tail -1; }

# Print a --name-status listing with the migrations themselves (.sql / .exs — every
# runner we target writes one of the two) called out, and the tool's bookkeeping
# collapsed to a count. Drizzle emits a meta/*.json snapshot per migration, which
# otherwise doubles the listing and buries the four filenames that matter. Nothing
# is hidden: the remainder is always counted out loud.
show_files() {
  local listing="$1" mig other
  mig="$(printf '%s\n' "$listing" | grep -E '\.(sql|exs)$')"
  other="$(printf '%s\n' "$listing" | grep -vE '\.(sql|exs)$' | grep -c . | tr -d ' ')"
  [ -n "$mig" ] && printf '%s\n' "$mig" | sed 's/^/  /'
  [ "$other" -gt 0 ] && echo "  (+ $other supporting file(s) — snapshots / journal)"
  return 0
}

# --- record ----------------------------------------------------------------
if [ "$CMD" = "record" ]; then
  {
    echo "commit=$CUR_COMMIT"
    echo "tree=$CUR_TREE"
    echo "dir=$DIR"
    echo "scope=$SCOPE"
    echo "at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } > "$MARKER"
  echo "recorded: $TARGET_NAME dev DB migrated through $(git -C "$WORKDIR" rev-parse --short HEAD) → $MARKER"
  exit 0
fi

[ "$CMD" = "check" ] || { usage >&2; exit 2; }

# --- check -----------------------------------------------------------------
echo "project=$TARGET_NAME"
echo "workdir=$WORKDIR"
echo "dir=$DIR"
echo "scope=$SCOPE"
echo "apply=${APPLY:-<none configured>}"
[ -n "$NOTE" ] && echo "note=$NOTE"

PENDING=0

# 1) ARRIVED — what this sync just brought in. Only meaningful when the caller
#    passed the pre-sync ref; /bp:worktree-start creating a fresh tree has no before.
if [ -n "$BEFORE" ] && git -C "$WORKDIR" rev-parse -q --verify "$BEFORE^{commit}" >/dev/null 2>&1; then
  ARRIVED="$(git -C "$WORKDIR" diff --name-status "$BEFORE..HEAD" -- "$DIR" 2>/dev/null)"
  if [ -n "$ARRIVED" ]; then
    echo "ARRIVED (in this sync):"
    show_files "$ARRIVED"
  else
    echo "ARRIVED: none"
  fi
fi

# 2) UNAPPLIED — the drift signal. Tree-hash equality is the cheap definitive
#    "nothing changed", and it holds across branch switches where the commit
#    differs but the migration set is identical.
M_TREE="$(m_get tree)"; M_COMMIT="$(m_get commit)"; M_AT="$(m_get at)"
if [ -n "$M_TREE" ] && [ "$M_TREE" = "$CUR_TREE" ]; then
  echo "UNAPPLIED: none — dev DB recorded current as of $M_AT"
elif [ -n "$M_COMMIT" ] && git -C "$WORKDIR" rev-parse -q --verify "$M_COMMIT^{commit}" >/dev/null 2>&1; then
  UNAPPLIED="$(git -C "$WORKDIR" diff --name-status "$M_COMMIT..HEAD" -- "$DIR" 2>/dev/null)"
  if [ -n "$UNAPPLIED" ]; then
    echo "UNAPPLIED (since the apply recorded $M_AT):"
    show_files "$UNAPPLIED"
    PENDING=1
  else
    echo "UNAPPLIED: none — dev DB recorded current as of $M_AT"
  fi
else
  # No marker, or one pointing at a commit this tree has never heard of (fresh
  # worktree with scope=worktree, first run after this tooling shipped, rebased
  # history). Unknown is NOT clean.
  echo "UNAPPLIED: UNKNOWN — no recorded apply for this database."
  echo "  Every migration in $DIR may or may not be applied. Migration runners are"
  echo "  idempotent: running the apply now is a no-op if the DB is already current,"
  echo "  and it establishes the baseline either way."
  PENDING=1
fi

# 3) BRANCH-ONLY — migrations this branch invented, which do not exist on main.
#    Under scope=repo these are the ones whose apply reaches every other work tree.
if git -C "$WORKDIR" rev-parse -q --verify origin/main >/dev/null 2>&1; then
  OWN="$(git -C "$WORKDIR" diff --name-only "origin/main...HEAD" -- "$DIR" 2>/dev/null)"
  if [ -n "$OWN" ]; then
    echo "BRANCH-ONLY (not on origin/main):"
    show_files "$OWN"
    [ "$SCOPE" = "repo" ] && echo "  ⚠ scope=repo — every work tree of $TARGET_NAME shares this dev DB."
  fi
fi

# 4) The repo's own status command — ground truth from the database. Bounded and
#    non-fatal: a probe against an unreachable DB (or one that compiles the
#    project first, like `mix ecto.migrations`) would otherwise wedge an
#    interactive command, and the git work this follows already succeeded either
#    way. macOS ships neither `timeout` nor `gtimeout`, so the bound is hand-rolled
#    rather than delegated — one code path, present on every machine.
#
#    `set -m` puts the probe in its own process group so the kill reaches the
#    whole tree; killing the subshell alone would leave a compile running.
run_bounded() {                                  # secs, command; result in $BOUNDED_OUT, rc 124 = timed out
  local secs="$1" cmd="$2" tmp pid waited=0 rc
  tmp="$(mktemp)"
  set -m
  ( cd "$WORKDIR" && eval "$cmd" ) >"$tmp" 2>&1 &
  pid=$!
  set +m
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge "$secs" ]; then
      # Drop the job from the table BEFORE signalling it. Disowning afterwards is
      # too late: the shell reaps it during the TERM/KILL gap and prints
      # "Terminated: 15" across the report we are about to render.
      disown "$pid" 2>/dev/null || true
      kill -TERM -"$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null
      sleep 1
      kill -KILL -"$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null
      BOUNDED_OUT="$(cat "$tmp")"; rm -f "$tmp"
      return 124
    fi
    sleep 1; waited=$((waited + 1))
  done
  wait "$pid"; rc=$?
  BOUNDED_OUT="$(cat "$tmp")"; rm -f "$tmp"
  return $rc
}

if [ -n "$STATUS" ]; then
  echo "STATUS probe (\`$STATUS\`):"
  BOUNDED_OUT=""
  run_bounded "${CC_MIGRATION_PROBE_TIMEOUT:-40}" "$STATUS"; RC=$?
  case $RC in
    0)   : ;;
    124) echo "  probe timed out — treat the file signals above as the answer." ;;
    *)   echo "  probe failed (exit $RC) — dev DB unreachable or not running; the file signals above still stand." ;;
  esac
  [ -n "$BOUNDED_OUT" ] && printf '%s\n' "$BOUNDED_OUT" | sed 's/^/  /'
fi

[ "$PENDING" = 1 ] && { echo "VERDICT=pending"; exit 10; }
echo "VERDICT=current"
exit 0
