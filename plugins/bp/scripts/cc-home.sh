# cc-home.sh — sourced, never run. Where the runner's docs and templates live, on any machine.
#
#   . "$DIR/cc-home.sh"; CC_HOME="$(cc_home "$DIR")"
#
# The same scripts run from three layouts, and the processes/ and templates/ their prompts name sit at a
# different depth in each:
#   - a source checkout           <home>/scripts/lib/<script>       → <home> is two up
#   - an installed plugin         <plugin root>/scripts/<script>    → one up ($CLAUDE_PLUGIN_ROOT)
#   - a sprint session's copy     <state>/<run>.bin/<script>        → nowhere near it: the launch wrote
#                                 .cc_home beside the copy, and the hooks export CC_RUNNER_HOME
# Precedence: CC_RUNNER_HOME, the .cc_home breadcrumb, $CLAUDE_PLUGIN_ROOT, then whichever of one or two
# levels up holds processes/unattended-runs.md. Empty when none does — callers say so rather than guess.

cc_home() {   # cc_home <dir of the calling script>
  local d="$1" c
  [ -n "${CC_RUNNER_HOME:-}" ] && { echo "$CC_RUNNER_HOME"; return; }
  [ -f "$d/.cc_home" ] && { cat "$d/.cc_home"; return; }
  [ -n "${CLAUDE_PLUGIN_ROOT:-}" ] && [ -f "$CLAUDE_PLUGIN_ROOT/processes/unattended-runs.md" ] && { echo "$CLAUDE_PLUGIN_ROOT"; return; }
  for c in "$d/../.." "$d/.."; do
    [ -f "$c/processes/unattended-runs.md" ] && { (cd "$c" && pwd); return; }
  done
  return 0   # nothing found: empty, not a failure — callers run under set -e and say so themselves
}

# The default plan-state home: the user's own Claude config area, never a repo. Config plans.state_dir
# (or CC_PLAN_STATE_DIR) overrides it.
cc_plan_state_default() { echo "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/cc-plans"; }
