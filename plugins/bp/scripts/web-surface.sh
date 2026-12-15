#!/usr/bin/env bash
# Does this work tree have a web UI a browser can be driven through?
#
#   eval "$(scripts/lib/web-surface.sh [WORKDIR])"
#
# Exports:  WEB_SURFACE (0|1)  WEB_REASON (why)  WEB_DEV_CMD (best guess, may be empty)
#
# Shared by /bp:review (which runs the browser leg in parallel with the diff review) and
# /browser-test (standalone). Kept in one place so the two can't drift into disagreeing
# about whether a repo is testable — that disagreement is invisible until a repo either
# silently skips its browser pass or tries to launch a server that doesn't exist.
#
# The registry `demo` field is a fast-path confirmation, NOT the sole test: a `demo: none`
# repo can still have a web UI, and a `demo: required` one might ship its surface elsewhere.
set -euo pipefail

WORKDIR="${1:-$PWD}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
[ -d "$WORKDIR" ] || { echo "web-surface.sh: no such workdir: $WORKDIR" >&2; exit 2; }

WEB=0; REASON="no dev server or web framework found"; CMD=""

# Registry says the repo has a user-visible surface. Resolve from WORKDIR, not $PWD —
# /bp:review can be driven from the hub against another repo, and resolving the caller's
# directory instead would read the wrong project's `demo` field.
if TARGET_EXPORTS="$(cd "$WORKDIR" && "$DIR/target.sh" 2>/dev/null)"; then
  eval "$TARGET_EXPORTS"
  [ "${TARGET_DEMO:-none}" = "required" ] && { WEB=1; REASON="registry demo=required"; }
fi

PKG="$WORKDIR/package.json"
if [ -f "$PKG" ]; then
  if grep -qE '"(dev|start)"[[:space:]]*:' "$PKG" &&
     grep -qiE '"(next|vite|react-scripts|@remix-run|astro|nuxt|vue|svelte|@sveltejs|express|@angular)' "$PKG"; then
    WEB=1; REASON="package.json: dev/start script + web framework"
    grep -qE '"dev"[[:space:]]*:' "$PKG" && CMD="npm run dev" || CMD="npm start"
  fi
fi
if grep -riqE 'phoenix' "$WORKDIR/mix.exs" 2>/dev/null; then
  WEB=1; REASON="mix.exs: phoenix"; CMD="mix phx.server"
fi
if [ -f "$WORKDIR/config/routes.rb" ]; then
  WEB=1; REASON="rails: config/routes.rb"; CMD="bin/rails server"
fi

printf 'export WEB_SURFACE=%q\n' "$WEB"
printf 'export WEB_REASON=%q\n'  "$REASON"
printf 'export WEB_DEV_CMD=%q\n' "$CMD"
