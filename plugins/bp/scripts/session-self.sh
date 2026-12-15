#!/usr/bin/env bash
# Who is the Claude session this runs under? Its name and the permission mode it runs in — what
# /bp:build-plan needs to launch sprints in the same mode, and to suggest the main thread's name
# (plan 3: the plan's main thread launches and lets go; there is no hub to register).
#
#   session-self.sh            # SELF_NAME, SELF_SESSION_ID, SELF_MODE, SELF_MODE_SOURCE, SELF_MODE_OK
#
# SELF_MODE_SOURCE is flag | settings | guess: only `flag` is certain — a Shift+Tab after launch is invisible
# from here, so any other source is confirmed with the builder. SELF_MODE_OK=0 for default (prompts on every
# tool) and plan (can't edit): no sprint runs unattended in either, and the runner refuses to launch one.
# SELF_MODE_WARN=1 for acceptEdits: it runs, but every shell command waits on a yes in the sprint's thread.
# Exit 1 when not running inside a Claude session.
set -euo pipefail
CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"   # where Claude Code keeps its sessions and user settings

# Walk up the process tree to the `claude` process that has a session file. Prints "<pid>\t<command>".
claude_ancestor() {
  local p="$$" line cmd
  while [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null; do
    line="$(ps -o ppid=,command= -p "$p" 2>/dev/null || true)"; [ -n "$line" ] || break
    cmd="$(printf '%s' "$line" | sed -E 's/^ *[0-9]+ //')"
    case "$cmd" in claude|claude\ *|*/claude|*/claude\ *)
      [ -f "$CFG/sessions/$p.json" ] && { printf '%s\t%s\n' "$p" "$cmd"; return 0; } ;; esac
    p="$(printf '%s' "$line" | awk '{print $1}')"
  done
  return 1
}
mode_of() {   # mode_of <command line> <cwd> — "<mode>\t<source>"
  case "$1" in
    *--dangerously-skip-permissions*) printf 'bypassPermissions\tflag\n'; return ;;
    *--permission-mode[\ =]*) printf '%s\tflag\n' "$(printf '%s' "$1" | sed -E 's/.*--permission-mode[ =]([A-Za-z]+).*/\1/')"; return ;;
  esac
  local f m   # no flag: the settings' defaultMode, most specific first
  for f in "$2/.claude/settings.local.json" "$2/.claude/settings.json" "$CFG/settings.json"; do
    m="$(jq -r '.permissions.defaultMode // empty' "$f" 2>/dev/null || true)"
    [ -n "$m" ] && { printf '%s\tsettings\n' "$m"; return; }
  done
  printf 'default\tguess\n'
}

A="$(claude_ancestor)" || { echo "session-self: not running inside a Claude session" >&2; exit 1; }
PID="${A%%$'\t'*}"; F="$CFG/sessions/$PID.json"
MS="$(mode_of "${A#*$'\t'}" "$(jq -r '.cwd // empty' "$F")")"
MODE="${MS%%$'\t'*}"
printf 'SELF_NAME=%q\n' "$(jq -r '.name // empty' "$F")"
printf 'SELF_SESSION_ID=%q\n' "$(jq -r '.sessionId // empty' "$F")"
echo "SELF_MODE=$MODE"
echo "SELF_MODE_SOURCE=${MS#*$'\t'}"
case "$MODE" in default|plan) echo "SELF_MODE_OK=0" ;; *) echo "SELF_MODE_OK=1" ;; esac
[ "$MODE" = acceptEdits ] && echo "SELF_MODE_WARN=1" || echo "SELF_MODE_WARN=0"
