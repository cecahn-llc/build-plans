#!/usr/bin/env bash
# The plan runner: the supervisor of one live sprint session per build plan. The session itself is a
# named Remote Control session the builder opens from the Claude app and drives from its own thread — or, with
# config.sh `capabilities.remote_control` off, the same tmux session in plain `claude`, which the builder attaches
# to (rc-launch.sh --plain). The
# sprint moves ITSELF between stages — its Stop hook (session-hook.sh) asks `stage` what's next and keeps the
# turn going — and asks the builder in that thread at its stops (plan 3: the plan's main thread launches and
# lets go). The runner starts the session in the permission mode /bp:build-plan gave it, reopens it
# when the builder runs /bp:build-plan again (`resume`), and records its spend; it never types into a
# session or drives one (#127), so a run needs no timer. The contract is processes/unattended-runs.md; the
# decisions behind it plan 1's live Remote Control ADR and plan 3's builder-drives-sprint-threads ADR.
#
#   plan-execute.sh <project> <plan-id> init <sprint-issue> [--label <l>] [--parallel-with <n,n>] [--mode <m>]
#   plan-execute.sh <project> <plan-id> init --checkpoint <label> --title <name> [--mode <m>]   # a checkpoint line, e.g. 3c
#   plan-execute.sh <project> <plan-id> init --planning <label> --title <name> [--parallel-with <n|p<l>,…>] [--mode <m>]   # an unfiled sprint, e.g. 5
#   plan-execute.sh <project> <plan-id> rekey  --sprint p<label> --to <issue>   # a planning run, approved: now the sprint's run
#   plan-execute.sh <project> <plan-id> merged --sprint <n>        # MERGED <pr> | OPEN <pr> | NONE — its PR into the plan branch
#   plan-execute.sh <project> <plan-id> step   [--sprint <n>]
#   plan-execute.sh <project> <plan-id> stop   [--sprint <n>]      # stop supervising; the session stays open
#   plan-execute.sh <project> <plan-id> status [--sprint <n>]
#   plan-execute.sh <project> <plan-id> machine                    # who holds the checkout; live runs machine-wide
#   plan-execute.sh <project> <plan-id> stage  [--sprint <n>] [--cache]  # read-only: STAGE, SIG, PROMPT — the Stop hook's question
#   plan-execute.sh <project> <plan-id> finish --sprint <n>        # the Stop hook at `done`: the run numbers into the PR, supervision over
#   plan-execute.sh <project> <plan-id> resume                     # step every live run: RESUME <sprint> reopened|running|finished|failed
#
# --mode is the permission mode the sprint's session launches in — the main thread's own (session-self.sh);
# default and plan are refused, since a sprint can't run unattended in either. Absent → auto.
#
# Two plans at once (#120). A plan's main run whose project checkout is held by ANOTHER plan's open session
# doesn't wait: it takes its own worktree (and port) at its first step and stays there for the whole run.
# It is still its plan's main run, not a lane. A plan that starts alone keeps the checkout, as before.
#
# Lanes (#110; plan 1's lanes ADR). The plan's first run is its MAIN run — today's file, name, checkout
# and name, so a plan running one sprint behaves exactly as before. While it's live, `init` starts a
# sprint the plan names as parallel (--parallel-with lists the sprints it may run beside) as a LANE: its
# own state file, its own worktree cut from the freshly refreshed plan branch, its own dev-server port,
# never the main checkout's claim. At most CC_PLAN_LANES runs at once (default 2, the main run included).
# `--sprint <n>` addresses whichever run holds that sprint; without it a command addresses the main run,
# and `step` steps the main run and then every live lane.
#
# Checkpoints (#115). A checkpoint line runs as the plan's main run too, keyed `c<label>` (state
# `kind: checkpoint`, session files .sc<label>.*): its session writes the checkpoint doc by
# processes/build-plans.md §8 and leaves a receipt, tmp/checkpoints/plan-<id>-<label>.md (url:, status:,
# title:, deciding:). No branch, no goal, no review, no PR — the receipt's status is its stage (#194): absent →
# `start` (design the trial); `designing` → `design`, its one stop, where the builder approves the trial design
# and confirms their homework; `running` → `trial` (play it, write the doc); `open` → `done`, when the runner
# stops supervising and the session tells the builder in its thread. The builder answers in the doc;
# /bp:build-plan ticks it. Never a lane.
#
# Plan environments (#114). `init` of a main run ensures the plan's own preview (plan-env.sh ensure — a
# no-op for a project without an `environments` block); its URL is recorded as .preview_url and handed to
# the session as CC_PREVIEW_URL. A failure is a warning, never a refusal: the sprint runs without it.
#
# Files in $CC_PLAN_STATE_DIR (config.sh `plans.state_dir`, default ${CLAUDE_CONFIG_DIR:-~/.claude}/cc-plans):
#   <repo>-<plan>.json                the plan's main run — the runner's, under its lock
#   <repo>-<plan>.lane.<sprint>.json  a lane's run, same shape plus lane/worktree/port, under its own lock
#   <repo>-<plan>.s<sprint>.*         that sprint's session, so a finished sprint's still-open session
#                                     never touches the next one's files:
#     .session.json   what the hooks report (working / idle / waiting, the builder's last input, spend) —
#                     written by the hooks only; the runner never writes it after init
#     .control.json   what the hooks read (name, link, where the runner copy is) — written by the runner only
#     .nudged         when the runner launched it with a prompt — the runner's own "it's busy now" mark
#     .settings.json · .system.md · .bin/   what the session is launched with
# None of it is a record: questions and answers live in the sprint's thread, decisions worth keeping in ADRs, the
# run numbers in the PR body. Nothing here merges into main or opens the plan's PR.
#
# Exit codes: 0 ok (including "nothing to do"), 1 no state / bad state, 2 usage.
# Test seams: CC_TMUX_BIN, CC_RC_LAUNCH, CC_STAGE_SH, CC_PLAN_STATE_DIR, CC_WORKTREE_CREATE, CC_PLAN_REFRESH, CC_PLAN_ENV,
# CC_PORT_BUSY (a command that exits 0 when its port argument is taken), CC_TAKEOVER_TRIES,
# CC_CP_WORKTREE (prints a checkpoint run's own worktree path, in place of the detached git worktree).
# CC_RUNS_DIR (where the sprint's stop receipts are read).
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$DIR/plan-branch.sh"
. "$DIR/cc-home.sh"
# Where the docs and templates its prompts name live — a source checkout, an installed plugin, or (for a
# sprint's own copy in its .bin/) wherever the run was launched from (cc-home.sh).
CC_HOME="$(cc_home "$DIR")"

usage() { sed -n '11,25p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
die()   { echo "plan-execute: $1" >&2; exit "${2:-2}"; }   # $2 is the exit code, never part of the message
log()   {   # stderr, and the run's own log file once the state dir exists — resume quotes its last line
  local l; l="[plan-execute] $(date '+%F %T') $*"; echo "$l" >&2
  [ -n "${LOGFILE:-}" ] && [ -d "$(dirname "$LOGFILE")" ] && echo "$l" >> "$LOGFILE" 2>/dev/null || true
}
# step_exit <exit> <why> [code] — every way a `step` ends goes through here, so the log says which exit the
# step took and why: one line per run per step, `step <run> #<sprint> stage=<s> status=<s> exit=<exit> — <why>` (#125).
step_log() {
  local run sp st stt
  run="$(basename "${STATE:-?}" .json)"
  if [ -f "${STATE:-}" ]; then sp="$(jq -r '.sprint // "?"' "$STATE")"; st="$(jq -r '.stage // "?"' "$STATE")"; stt="$(jq -r '.status // "?"' "$STATE")"
  else sp="${SPRINT_SEL:-?}"; st="-"; stt="-"; fi
  log "step $run #$sp stage=$st status=$stt exit=$1 — $2"
}
step_exit() { step_log "$1" "$2"; exit "${3:-0}"; }

[ $# -ge 3 ] || usage
PROJECT="$1" PLAN_ID="$2" CMD="$3"; shift 3
case "$PLAN_ID" in ''|*[!0-9]*) die "plan id must be a number, got '$PLAN_ID'";; esac
SPRINT_SEL="" PARALLEL_WITH="" CHECKPOINT="" CP_TITLE="" PLANNING="" REKEY_TO="" LABEL="" MODE="" REST=()
while [ $# -gt 0 ]; do
  case "$1" in
    --label)           LABEL="${2:-}"; shift 2 ;;
    --label=*)         LABEL="${1#*=}"; shift ;;
    --mode)            MODE="${2:-}"; shift 2 ;;
    --mode=*)          MODE="${1#*=}"; shift ;;
    --sprint)          SPRINT_SEL="${2:-}"; shift 2 ;;
    --sprint=*)        SPRINT_SEL="${1#*=}"; shift ;;
    --parallel-with)   PARALLEL_WITH="${2:-}"; shift 2 ;;
    --parallel-with=*) PARALLEL_WITH="${1#*=}"; shift ;;
    --checkpoint)      CHECKPOINT="${2:-}"; shift 2 ;;
    --checkpoint=*)    CHECKPOINT="${1#*=}"; shift ;;
    --planning)        PLANNING="${2:-}"; shift 2 ;;
    --planning=*)      PLANNING="${1#*=}"; shift ;;
    --to)              REKEY_TO="${2:-}"; shift 2 ;;
    --to=*)            REKEY_TO="${1#*=}"; shift ;;
    --title)           CP_TITLE="${2:-}"; shift 2 ;;
    --title=*)         CP_TITLE="${1#*=}"; shift ;;
    *)                 REST+=("$1"); shift ;;
  esac
done
set -- ${REST[@]+"${REST[@]}"}
[ -z "$SPRINT_SEL" ] || [[ "$SPRINT_SEL" =~ ^([0-9]+|[cp][0-9a-z]+)$ ]] || die "--sprint takes an issue number (or c<label> for a checkpoint, p<label> for a planning run), got '$SPRINT_SEL'"
[ -z "$PLANNING" ] || [[ "$PLANNING" =~ ^[0-9][0-9a-z]*$ ]] || die "--planning takes the line's sprint label, e.g. 5, got '$PLANNING'"
[ -z "$REKEY_TO" ] || [[ "$REKEY_TO" =~ ^[0-9]+$ ]] || die "--to takes the sprint issue's number, got '$REKEY_TO'"
[ -z "$CHECKPOINT" ] || [[ "$CHECKPOINT" =~ ^[0-9][0-9a-z]*$ ]] || die "--checkpoint takes the line's sprint label, e.g. 3c, got '$CHECKPOINT'"
[ -z "$LABEL" ] || [[ "$LABEL" =~ ^[0-9][0-9a-z]*$ ]] || die "--label takes the plan line's sprint label, e.g. 1b, got '$LABEL'"
[ -z "$MODE" ] || [[ "$MODE" =~ ^[A-Za-z]+$ ]] || die "--mode takes a permission mode, e.g. auto, got '$MODE'"
case "$PARALLEL_WITH" in *[!0-9a-z,]*) die "--parallel-with takes issue numbers (or p<label> for an unfiled sprint), e.g. 12,p5";; esac

# The registry of the command center the run belongs to — a copy of this script in a session's .bin/ would
# otherwise look for it beside itself.
# Precedence: the environment, then a registry.json at the home, then the config's `registry` (config.sh
# never overrides one already exported).
[ -n "${CC_REGISTRY:-}" ] || { [ -n "$CC_HOME" ] && [ -f "$CC_HOME/registry.json" ] && export CC_REGISTRY="$CC_HOME/registry.json"; }
ENV_STATE_DIR="${CC_PLAN_STATE_DIR:-}" ENV_REMOTE_CONTROL="${CC_REMOTE_CONTROL:-}"   # explicit env values win over the config file
eval "$("$DIR/config.sh" 2>/dev/null || true)"
[ -n "${CC_REGISTRY:-}" ] && export CC_REGISTRY
T="$("$DIR/target.sh" "$PROJECT")" || die "unknown project '$PROJECT'"
eval "$T"
[ -n "${TARGET_REPO:-}" ] || die "$PROJECT has no repo — the runner needs GitHub"
STATE_DIR="${ENV_STATE_DIR:-${CC_PLAN_STATE_DIR:-$(cc_plan_state_default)}}"
# Hand the resolved value down: config.sh exported its own, so a nested call (resume → step) would otherwise
# read the config's state dir instead of the one an explicit environment named.
export CC_PLAN_STATE_DIR="$STATE_DIR"
# Remote Control is a choice (config.sh capabilities.remote_control); off → plain tmux sessions. An explicit
# environment value wins, like the state dir — and is handed down the same way.
RC_ON="${ENV_REMOTE_CONTROL:-${CC_REMOTE_CONTROL:-0}}"; export CC_REMOTE_CONTROL="$RC_ON"
STEM="$STATE_DIR/${TARGET_REPO##*/}-$PLAN_ID"
MAIN_STATE="$STEM.json"
STATE="$MAIN_STATE"
# --sprint picks the run holding that sprint: the main run, else its lane file (which may not exist yet).
if [ -n "$SPRINT_SEL" ] && ! { [ -f "$MAIN_STATE" ] && [ "$(jq -r .sprint "$MAIN_STATE")" = "$SPRINT_SEL" ]; }; then
  STATE="$STEM.lane.$SPRINT_SEL.json"
fi
LOCK="$STATE.lock"
LOGFILE="${STATE%.json}.log"   # one per run (main or lane), appended by log()
LANES_MAX="${CC_PLAN_LANES:-2}"   # runs at once per plan, the main run included — set before the run
# Every plan of a project works in the same primary checkout. The checkout is CLAIMED by a plan for its
# session's whole life — not just the step that launched it — and released at done or stop (#106).
CO_LOCK="$STATE_DIR/checkout-$(printf '%s' "$TARGET_PATH" | shasum | cut -c1-12).lock"
TMUX_BIN="${CC_TMUX_BIN:-tmux}"
RC_LAUNCH="${CC_RC_LAUNCH:-$DIR/rc-launch.sh}"
STAGE_SH="${CC_STAGE_SH:-$DIR/stage.sh}"
WT_CREATE="${CC_WORKTREE_CREATE:-$DIR/worktree-create.sh}"
PLAN_ENV="${CC_PLAN_ENV:-$DIR/plan-env.sh}"
REFRESH="${CC_PLAN_REFRESH:-}"
PORT_BUSY="${CC_PORT_BUSY:-}"
PORT_FIRST=5200   # lanes' dev servers start here; the main run keeps the app's own port

now()  { date -u +%Y-%m-%dT%H:%M:%SZ; }
epoch(){ date +%s; }
get()  { jq -r "$1" "$STATE"; }
upd()  { local t; t="$(mktemp "$STATE.XXXXXX")"; jq "$@" "$STATE" > "$t" && mv "$t" "$STATE"; }   # atomic, under the lock
# The sprint's session files, by sprint number (#3 of the review): set once the sprint is known.
sprint_files() {
  SS="$STEM.s$1"; SF="$SS.session.json"; CTL="$SS.control.json"; NUDGED="$SS.nudged"
  SETTINGS="$SS.settings.json"; SPF="$SS.system.md"; BIN="$SS.bin"
}
sget() { jq -r "$1" "$SF" 2>/dev/null || echo null; }
cupd() { local t; t="$(mktemp "$CTL.XXXXXX")"; jq "$@" "$CTL" > "$t" && mv "$t" "$CTL"; }
is_cp()     { [ "$(get '.kind // "sprint"')" = checkpoint ]; }
is_planning() { [ "$(get '.kind // "sprint"')" = planning ]; }   # an unfiled sprint, filed and planned by its own session (#152)
issue_url() { if is_cp || is_planning; then echo "https://github.com/$TARGET_REPO"; else echo "https://github.com/$TARGET_REPO/issues/$(get .sprint)"; fi; }
cp_receipt() { echo "$(workdir)/tmp/checkpoints/plan-$PLAN_ID-$(get .label).md"; }
# cp_field <key> — one line of the receipt, forgiving of how it was typed: a list bullet or bold key, quotes,
# trailing spaces and CRLF are all the same value.
cp_field()   { [ -f "$(cp_receipt)" ] || return 0; tr -d '\r' < "$(cp_receipt)" | sed -nE "s/^[[:space:]]*[-*]?[[:space:]]*\**$1\**:\**[[:space:]]*//Ip" | head -1 \
               | sed -E 's/[[:space:]]+$//; s/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/'; }
# record_spend — the sprint's spend, from the session's own status file (its status line writes the running
# cost, which spans reopens of one session; a brand-new session starts from zero, so a change of session banks
# what the last one spent). Read at every step AND at the finish: a session the hook drives to its PR never
# meets a step, and a re-keyed planning run never did (#164). Recorded, never capped (plan 3's spend ADR).
record_spend() {
  local sid c a; sid="$(sget '.session_id // empty')"; c="$(sget '.cost // 0')"; a="$(sget '.asks // 0')"
  case "$c" in ''|null) c=0 ;; esac
  case "$a" in ''|null) a=0 ;; esac
  [ -n "$sid" ] && upd --arg s "$sid" '.session_id=$s'
  upd --arg sid "$sid" --argjson c "$c" --argjson a "$a" '.asks=$a |
    (if (.cost_sid // "") != "" and $sid != "" and .cost_sid != $sid then .spend_base += (.last_cost // 0) else . end)
    | (if $sid != "" then .cost_sid=$sid else . end) | .last_cost=$c | .spend_sprint=(.spend_base + $c)'
  cupd --argjson b "$(get .spend_base)" '.spent_before=$b'   # the status line shows the sprint's whole spend
}
# The thread's name: `<project> S<plan>.<label> <short desc>` — what it is first, so a cut-off name still says
# which sprint (plan 3). Never an issue number; it doesn't change when a planning run is re-keyed.
run_name() {   # run_name <label> <title>
  local t; t="$(printf '%s' "$2" | sed -E 's/^Sprint [0-9a-z]+: *//; s/[^A-Za-z0-9 ·#.,:_-]+/ /g; s/ +/ /g; s/^ //' | cut -c1-40 | sed -E 's/ +$//')"
  echo "$PROJECT S$PLAN_ID.$1${t:+ $t}"
}

# ── Stage: re-derived from the receipts every step, never trusted from the session ───────────────────
workdir() { local w; w="$(get '.worktree // empty')"; echo "${w:-$TARGET_PATH}"; }
# The receipts are read from the run's own work tree — a lane's plan, review and browser docs live in its
# worktree's tmp/, and stage.sh inspects whichever registered work tree it's run from.
# `stage_vars cache` reuses stage.sh's cached facts — for the busy steps, where the stage is only recorded,
# never acted on, so they cost no GitHub round-trip while nothing local has changed.
# The runner keeps its own cache file, so its key never evicts the session's own /bp:review and /bp:pr entries.
stage_vars() { ( cd "$(workdir)" 2>/dev/null && CC_STAGE_CACHE="$(workdir)/tmp/stage.runner.env" "$STAGE_SH" "$PROJECT" --issue "$(get .sprint)" --plan "$PLAN_ID" ${1:+--cache} 2>/dev/null ); }
BASE_SHA_SEEN=""
derive_stage() {   # [cache] — sets DERIVED (the stage) and BASE_SHA_SEEN — no subshell, so both survive
  local S; DERIVED=unknown; BASE_SHA_SEEN=""
  if is_planning; then   # filing and planning the sprint; its plan-note is the approval stop, `rekey` ends the kind
    if [ -s "$(run_receipt plan-note)" ]; then DERIVED=approve; else DERIVED=file; fi
    return 0
  fi
  if is_cp; then   # a checkpoint's one receipt: its status is the stage — and never answered (the session never answers it)
    [ -d "$(workdir)" ] || return 0
    case "$( [ -n "$(cp_field url)" ] && cp_field status | tr '[:upper:]' '[:lower:]')" in
      designing) DERIVED=design ;;
      running)   DERIVED=trial ;;
      open)      DERIVED=done ;;
      *)         DERIVED=start ;;
    esac
    return 0
  fi
  S="$(stage_vars "${1:-}")" || return 0
  eval "$S"
  BASE_SHA_SEEN="${STAGE_BASE_SHA:-}"
  if   [ "${STAGE_HAS_BRANCH:-0}" != 1 ] || [ "${STAGE_HAS_PLAN:-0}" != 1 ]; then DERIVED=start
  elif [ "${STAGE_PR_STATE:-none}" = open ] && [ "${STAGE_BASE_MOVED:-0}" = 1 ] && [ -n "${STAGE_PLAN_BRANCH:-}" ]; then
    DERIVED=sync   # the merge race: the PR is open, but the plan branch moved since its review — not done yet
  elif [ "${STAGE_PR_STATE:-none}" = open ] && [ -n "${STAGE_PLAN_BRANCH:-}" ] && [ "${STAGE_REVIEW_FRESH:-0}" != 1 ]; then
    DERIVED=review   # an open plan-route PR whose review went stale (a sync made a merge commit) — re-review, /bp:pr merges it
  elif [ "${STAGE_PR_STATE:-none}" = open ] && [ -n "${STAGE_PLAN_BRANCH:-}" ] && [ "${STAGE_REVIEW_CLEAN:-0}" = 1 ]; then
    DERIVED=pr       # open, fresh and clean, yet not merged — plan-merge held it for a passing reason (the lock, offline): /bp:pr again
  elif [ "${STAGE_PR_STATE:-none}" = open ] || [ "${STAGE_PR_STATE:-none}" = merged ]; then DERIVED=done
  elif [ "${STAGE_HAS_REVIEW:-0}" = 1 ] && [ "${STAGE_REVIEW_FRESH:-0}" = 1 ]; then DERIVED=pr
  elif [ "${STAGE_HAS_REVIEW:-0}" = 1 ]; then DERIVED=review
  else DERIVED=build
  fi
  # The sprint's two stops (#128), the runner's only — attended runs and stage.sh never see them. Each lifts on a
  # receipt the sprint writes when the builder answers its ask in the thread: the plan approved, the HEAD tested.
  case "$DERIVED" in build|review|pr|sync)
    [ -e "$(run_receipt approved)" ] || { DERIVED=approve; return 0; } ;;
  esac
  if [ "$DERIVED" = pr ] && [ "${STAGE_PR_STATE:-none}" = none ] && [ "${STAGE_REVIEW_CLEAN:-0}" = 1 ]; then
    [ "$(cat "$(run_receipt tested)" 2>/dev/null)" = "$(git -C "$(workdir)" rev-parse HEAD 2>/dev/null)" ] || DERIVED=test
  fi
  return 0
}
run_receipt() { echo "${CC_RUNS_DIR:-$(workdir)/tmp/runs}/$(get .sprint).$1"; }   # approved · tested (holds the tested HEAD) · plan-note · builder-test
# stage_sig — what "progress" means at the end of a turn: the stage, HEAD, the work tree's changes and the plan
# branch's tip. A turn that ends with all four as the last one left them made no progress (#127's stuck rule).
stage_sig() {
  # The plan doc and the run's receipts live in gitignored tmp/, so they're read too: a re-plan is progress.
  { echo "$DERIVED"; git -C "$(workdir)" rev-parse HEAD 2>/dev/null; git -C "$(workdir)" status --porcelain 2>/dev/null; echo "$BASE_SHA_SEEN"
    cat "$(workdir)"/tmp/plans/"$(get .sprint)"-*.md "$(workdir)"/tmp/runs/"$(get .sprint)".* 2>/dev/null
    # A checkpoint's design lives in the docs app; its receipt's `designed:` line moves on every revision, so a
    # changed design is asked about again.
    if is_cp; then cat "$(cp_receipt)" 2>/dev/null; fi
    # A planning run's work lands on GitHub and in the docs app, and its first plan under the new issue's
    # number: its branch and every plan/receipt file it writes are the local trace that it moved (#152).
    if is_planning; then git -C "$(workdir)" branch --show-current 2>/dev/null
      ls -lT "$(workdir)"/tmp/plans "$(workdir)"/tmp/runs 2>/dev/null || ls -l --full-time "$(workdir)"/tmp/plans "$(workdir)"/tmp/runs 2>/dev/null; fi; } \
    | shasum | cut -c1-12
}
# The run's .stage is what the receipts say now, re-derived every step — not the stage the runner last
# prompted (that's .last_prompt.stage). A session that carries itself from start to PR in one long turn
# never needs a prompt, and the file used to show `start` the whole way (Sprint 3a).
record_stage() { [ "$DERIVED" = unknown ] || [ "$(get .stage)" = "$DERIVED" ] || upd --arg st "$DERIVED" '.stage=$st'; }
pr_number() { local S; S="$(stage_vars)" || return 0; eval "$S"; echo "${STAGE_PR_NUMBER:-}"; }

# ── What the session is launched with ────────────────────────────────────────────────────────────────
write_session_files() {
  local PREVIEW_TXT; PREVIEW_TXT="$(get '.preview_url // empty')"
  if [ -n "$PREVIEW_TXT" ] && [ "$(get '.preview_ok')" = false ]; then
    PREVIEW_TXT="$PREVIEW_TXT (CC_PREVIEW_URL) — it couldn't be checked when this run started, so open it first; if it doesn't load, the doc's Prototype line says so"
  elif [ -n "$PREVIEW_TXT" ]; then PREVIEW_TXT="$PREVIEW_TXT (CC_PREVIEW_URL)"
  else PREVIEW_TXT="not set up for this project — say so in the doc's Prototype line rather than inventing one"; fi
  # The hook asks the runner for the stage at every turn's end, so the whole lib travels with the session: a
  # long session outlives the runner snapshot it was launched from.
  mkdir -p "$BIN"
  cp -R "$DIR/." "$BIN/"
  printf '%s\n' "$CC_HOME" > "$BIN/.cc_home"
  cupd --arg p "$PROJECT" --argjson id "$PLAN_ID" --arg s "$(get .sprint)" --arg sd "$STATE_DIR" --arg home "$CC_HOME" \
    --arg run "$BIN/plan-execute.sh" --arg kind "$(get '.kind // "sprint"')" \
    '.project=$p | .plan_id=$id | .sprint=$s | .state_dir=$sd | .cc_home=$home | .runner=$run | .kind=$kind | del(.halt, .cap)'
  local RUNNER="$BIN/plan-execute.sh $PROJECT $PLAN_ID" N; N="$(get .sprint)"
  local H="$BIN/session-hook.sh $SF"
  # How the sprint asks the builder, in every prompt below: in this thread, with the thing to look at linked last.
  local ASK="A question with a \"(Recommended)\" option: take it, and mention the choice at your next stop. A question without one, a one-way door (a deploy, a migration on real data, an external send, a deletion, anything catastrophic under the product's quality policy) or a gap in the quality policy: ask the builder here, with AskUserQuestion — the options, the one you recommend marked (Recommended), and the link to what they're deciding on its own line at the bottom of the question. Nothing goes to the plan's main thread."
  jq -n --arg h "$H" --arg sd "$STATE_DIR" --arg home "$CC_HOME" --arg port "$(get '.port // empty')" --arg lane "$(get '.lane // false')" --arg pv "$(get '.preview_url // empty')" '{
    env: ({CC_UNATTENDED: "1", PLAYWRIGHT_MCP_ISOLATED: "true", CC_PLAN_STATE_DIR: $sd, CC_RUNNER_HOME: $home}
          + (if $lane == "true" then {CC_LANE: "1"} else {} end)
          + (if $pv != "" then {CC_PREVIEW_URL: $pv} else {} end)
          + (if $port != "" then {CC_DEV_PORT: $port} else {} end)),
    statusLine: {type: "command", command: ($h + " statusline")},
    hooks: {
      UserPromptSubmit: [{hooks: [{type: "command", command: ($h + " prompt")}]}],
      Stop:             [{hooks: [{type: "command", command: ($h + " stop"), timeout: 240}]}],
      PostToolUse:      [{matcher: "AskUserQuestion", hooks: [{type: "command", command: ($h + " answered")}]},
                         {matcher: "^(Agent|Task|Skill)$", hooks: [{type: "command", command: ($h + " posttool")}]}]
    }}' > "$SETTINGS"
  if is_cp; then cat > "$SPF" <<EOF
You are the live session for checkpoint $(get .label) of build plan $PLAN_ID for $PROJECT ("$(get .title)"), named "$(get .name)".
You drive yourself: when your turn ends, a hook reads your stage and gives you the next step. The builder drives this thread — they $(open_how), and what they type here comes before anything else. Hold to $CC_HOME/processes/unattended-runs.md and the checkpoint procedure, $CC_HOME/processes/build-plans.md §8:
- A checkpoint is a scenario trial, run in two passes. First DESIGN it: the doc in the plan folder's checkpoints/ from the checkpoint template, its Trial design filled (status: designing), the plan's line linked to it, and the receipt $(cp_receipt) — title:, deciding: (the one-line question), url: (the doc's reader URL), status: designing, designed: <the time> — then end your turn: the hook has you ask the builder to approve the design and confirm their homework. Approved → set the receipt's status to running and run the TRIAL in the same turn: play every scenario against the plan's preview, fill What happened (numbers per scenario, findings with screenshots, each fault traced to the file and function that cause it, the agent-as-user caveat beside the numbers), the options and a recommended default, set the doc's status to open, then the receipt's — and stop: say in this thread that it's written, with the doc's reader URL on its own line at the bottom.
- A line that still says I'll see / I'll decide is read as Trial / Learn. A line that already links a doc at status: designing is a design an earlier run left: pick it up — write the receipt and ask — rather than writing a new doc.
- The plan's preview is $PREVIEW_TXT. Play the trial there and take screenshots of it; never build or deploy anything for the checkpoint, and if what the trial needs isn't built yet, the design says so.
- Never play a scenario before the design is approved and the builder has said their homework is done.
- NEVER write the doc's Decision, and never set its status to answered: the decision is the builder's, in the doc.
- $ASK
- Post nothing to GitHub. Never merge, never push the plan branch.
EOF
    [ -z "$(get '.worktree // empty')" ] || cat >> "$SPF" <<EOF
- Another plan of $PROJECT holds its main checkout, so you work in your own worktree, $(workdir), a checkout of the plan branch — write the receipt there, and never work in $TARGET_PATH.
EOF
    return 0
  fi
  if is_planning; then cat > "$SPF" <<EOF
You are the live session for Sprint $(get .label) of build plan $PLAN_ID for $PROJECT ("$(get .title)"), named "$(get .name)". The sprint isn't filed yet: this is its PLANNING RUN (#152). You file it, plan it, stop once for approval, and then — the same session — build it as the sprint's ordinary run.
You drive yourself: when your turn ends, a hook reads your stage and gives you the next step. The builder drives this thread — they $(open_how), everything that needs them is asked here, and what they type here comes before anything else. Hold to $CC_HOME/processes/unattended-runs.md.
Filing and planning, in order — no stop in between. Pick up at the first step not yet done, and never file twice: if the plan's Sprint $(get .label) line already links an issue, steps 2–3 are done.
1. Read the plan (build-plans/$PLAN_ID-*/index.md in the docs service): its Sprint $(get .label) line's brief (Candidates, First, Done when), the Holds, and what earlier sprints left behind.
2. Run /bp:sprint-plan in planning mode — the Skill tool, skill bp:sprint-plan, args "$PROJECT --planning $PLAN_ID $(get .label)". It files the issues and the sprint issue without asking, writing every gate's call and the decisions into the sprint issue.
3. Record the sprint in the plan (build-plans.md §7): its line's "— not filed yet" becomes the sprint issue's link, Candidates/First/Done when drop, a "Filed Sprint $(get .label) as #<n>" Re-plans line — and label the sprint issue plan-$PLAN_ID.
4. Run /bp:issue-start — skill bp:issue-start, args "$PROJECT <n>". It writes the implementation plan into the sprint issue's body under the batch (not a comment). Where it says to end your turn at the plan-approval stop, DON'T yet — go straight on to step 5 in the same turn: this run's stop is step 5's note.$( [ -n "$(get '.worktree // empty')" ] && printf ' You are in your own worktree, %s, detached at the plan branch: create the sprint branch there with git checkout -b <n>-<slug> — never in the main checkout.' "$(workdir)")
5. Write tmp/runs/$N.plan-note: the sprint issue's URL, then its In plain terms, then the risk gate's call and any choice you took — under forty lines. End your turn: the hook then has you ask for the approval, which covers everything you filed.
- Approved → run $RUNNER rekey --sprint $N --to <n>, then mkdir -p tmp/runs && date -u > tmp/runs/<n>.approved, and carry on to the build as sprint #<n> in the same turn. Changes asked → edit what you filed in place (the issues, the sprint issue's body, the plan's line), rewrite the note, and end your turn.
- From the rekey on you are sprint #<n>'s run: build from the plan in its sprint issue's body, /bp:commit, /bp:review. /bp:review asks the builder to test when its browser pass starts; tested → git rev-parse HEAD > tmp/runs/<n>.tested, then /bp:pr.
- $ASK
- Post nothing else about your work to GitHub — no comments for questions, answers or progress. Never merge into main, and never open the plan's PR into main.
EOF
    [ "$(get '.lane // false')" = true ] && cat >> "$SPF" <<EOF
- You are a LANE: another sprint of this plan runs beside you in its own session. Work only in your worktree, $(workdir). Never push the plan branch yourself; /bp:pr merges into it under the plan's merge lock.
EOF
    return 0
  fi
  cat > "$SPF" <<EOF
You are the live session for sprint #$N of build plan $PLAN_ID for $PROJECT ($(issue_url)), named "$(get .name)".
You drive yourself: when your turn ends, a hook reads the sprint's stage from its receipts and gives you the next step. The builder drives this thread — they $(open_how), everything that needs them is asked here, and what they type here comes before anything else. Nothing goes to the plan's main thread. Hold to $CC_HOME/processes/unattended-runs.md:
- Work on your own. $ASK
- Your two stops are asks in this thread, each with its link on its own line at the bottom: the plan's approval (the sprint issue, $(issue_url)) and testing (the dev URL or the plan's preview, then the sprint issue). The hook tells you when to ask for approval; /bp:review asks for testing when its browser pass starts.
- Answers: a plan approved → mkdir -p tmp/runs && date -u > tmp/runs/$N.approved, then carry on in the same turn; changes asked → change the plan, write it again into the sprint issue's body (/bp:issue-start's re-plan, opening with what changed), and end your turn; tested → git rev-parse HEAD > tmp/runs/$N.tested, then run /bp:pr. The builder may also type the answer here instead of clicking — act on it the same way.
- Don't enter plan mode: write the plan, put it in the sprint issue's body (/bp:issue-start's sprint mode — no plan comment), and end your turn — the hook then has you ask for the approval.
- Post nothing else about your work to GitHub — no comments for questions, answers or progress. A decision that clears the ADR threshold goes to the plan folder's decisions/ as a proposed ADR; everything smaller lives in this conversation.
- Never merge into main, and never open the plan's PR into main.
EOF
  [ -z "$(get '.preview_url // empty')" ] || cat >> "$SPF" <<EOF
- The plan's own deployed preview is $(get .preview_url) (CC_PREVIEW_URL): the plan branch deploys there, with its own database. It is never production.$([ "$(get '.preview_ok')" = false ] && printf ' It could NOT be checked when this run started — open it before relying on it, and say so if it does not load.')
EOF
  if [ "$(get '.lane // false')" = true ]; then cat >> "$SPF" <<EOF
- You are a LANE: another sprint of this plan runs beside you in its own session. Work only in your worktree, $(workdir) — never the main checkout. Start your dev server on port $(get .port) (CC_DEV_PORT; --port overrides a port the app pins) and test that port. Never push the plan branch yourself: the runner refreshed it before you forked, and /bp:pr merges into it under the plan's merge lock — if the plan branch moved since your review, sync, re-review, then /bp:pr again.
EOF
  elif [ -n "$(get '.worktree // empty')" ]; then cat >> "$SPF" <<EOF
- Another plan of $PROJECT holds its main checkout, so you run in your own worktree, $(workdir), for this whole run — stay there even if the checkout frees up, and never work in $TARGET_PATH. You are this plan's main run, not a lane: $( [ "$(get '.refresh // empty')" = failed ] && echo "the runner could NOT refresh the plan branch before cutting your worktree (merging main into it failed) — before building, run /bp:issue-start's plan-route refresh yourself and resolve the conflict, asking the builder if it's ambiguous; the symlinks the worktree planted are expected untracked files, not work to commit" || echo "the runner refreshed the plan branch (main merged in, pushed) before cutting your worktree; /bp:issue-start may refresh it again, as a main run does"). Start your dev server on port $(get .port) (CC_DEV_PORT; --port overrides a port the app pins) and test that port.
EOF
  fi
  case "$(get '.migrations // empty')" in pending|unknown) cat >> "$SPF" <<EOF
- Your worktree's dev database may be behind its migrations: before starting the dev server, run $DIR/migrations.sh check $(workdir), and ask the builder before applying anything (processes/db-sync.md).
EOF
  ;; esac
}

stage_prompt() {   # the next step at a stage — the Stop hook's instruction, and a (re)launch's opening message
  if is_cp; then   # a checkpoint: design it, the builder approves, then the trial — `done` needs no prompt
    case "$1" in
      start)  echo "Next step: design checkpoint $(get .label) of plan $PLAN_ID (\"$(get .title)\") — follow $CC_HOME/processes/build-plans.md §8 steps 1–2: read the brief, write checkpoints/<date>-<slug>.md from the template with its Trial design filled and status: designing (homework included), link the plan's line to it, then write the receipt $(cp_receipt) — title:, deciding: (the one-line question), url: (the doc's reader URL), status: designing, designed: <the time> — and end your turn: that's the design stop. If the plan's line already links a doc at status: designing, an earlier run designed it: write the receipt from that doc and end your turn — never a second doc." ;;
      design) echo "The checkpoint's trial design is written: ask the builder, here, with AskUserQuestion — the question gives the trial in a few lines (what it learns, the scenarios, what's counted) and the homework the design lists, with the options \"Approved — homework done\", \"Change something\" (they say what under Other) and \"Not yet — homework pending\", and the doc's reader URL ($(cp_field url)) on its own line at the bottom. Approved → set the receipt's status to running and run the trial (§8 steps 4–6) in the same turn; changes → edit the design in the doc, set the receipt's designed: to the time, and end your turn (the hook has you ask again — don't ask in the same turn); not yet → end your turn. Never play a scenario before it's approved." ;;
      trial)  echo "Next step: the trial design is approved — run checkpoint $(get .label)'s trial, $CC_HOME/processes/build-plans.md §8 steps 4–6: play every scenario against the plan's preview (after each one, set the receipt's played: <n>/<total>), fill What happened, the options and a recommended default (never the Decision), set the doc's status to open, then the receipt's $(cp_receipt) status to open." ;;
    esac
    return 0
  fi
  if is_planning; then
    case "$1" in
      file)    echo "Next step: file and plan Sprint $(get .label) of plan $PLAN_ID (\"$(get .title)\") — pick up at the first step of your instructions not yet done (if the plan's line already links the sprint issue, don't file again): /bp:sprint-plan in planning mode, the sprint recorded in the plan and labelled plan-$PLAN_ID, /bp:issue-start (the plan into the sprint issue's body), then the note tmp/runs/$(get .sprint).plan-note — then end your turn: that's the approval stop." ;;
      approve) echo "The sprint is filed and planned: ask the builder to approve it, here, with AskUserQuestion — the question gives the sprint issue's In plain terms and the risk gate's call (tmp/runs/$(get .sprint).plan-note), with the options \"Approve it\", \"Change something\" (they say what under Other) and \"Not yet\", and the sprint issue's URL on its own line at the bottom. Approved → the rekey and the build, per your instructions; changes → edit in place and end your turn; not yet → end your turn." ;;
    esac
    return 0
  fi
  local LINKS; LINKS="$(issue_url)"
  case "$1" in
    start)   echo "Next step: start the sprint. Run the issue-start command (the Skill tool, skill bp:issue-start, args \"$PROJECT $(get .sprint)\") — branch, assignment, the plan written into the sprint issue's body — then end your turn: the hook then has you ask for the approval." ;;
    approve) echo "The sprint is at its plan-approval stop: ask the builder, here, with AskUserQuestion — the question gives the plan's In plain terms, with the options \"Approve it\", \"Change something\" (they say what under Other) and \"Not yet\", and the sprint issue's URL ($LINKS) on its own line at the bottom. Approved → mkdir -p tmp/runs && date -u > tmp/runs/$(get .sprint).approved, and build in the same turn; changes → re-plan (/bp:issue-start's re-plan) and end your turn; not yet → end your turn. Don't build before it's approved." ;;
    build)   echo "Next step: build the sprint from the plan in its sprint issue's body, committing as you go (/bp:commit), then run /bp:review." ;;
    review)  echo "Next step: the review is stale or unfinished — run /bp:review on HEAD and act on what it fixes. Before a PR is open, it asks the builder to test when its browser pass starts; with one open, a clean review goes back to /bp:pr." ;;
    test)    echo "The sprint is at its testing stop: the review is clean, but HEAD isn't the one the builder tested. Ask them, here, with AskUserQuestion — what changed since they last tested (or, if they haven't, what to test), with the options \"Tested, looks right\", \"Found problems\" (they say what under Other) and \"Not yet\", and on their own lines at the bottom the dev URL (or the plan's preview$( [ -n "$(get '.preview_url // empty')" ] && printf ', %s' "$(get .preview_url)")) and the sprint issue ($LINKS). Tested → git rev-parse HEAD > tmp/runs/$(get .sprint).tested, then /bp:pr; problems → fix them and /bp:review again; not yet → end your turn. Don't open the PR before it." ;;
    pr)      echo "Next step: the review at HEAD is fresh — run /bp:pr, and print the PR URL it gives." ;;
    sync)    echo "Next step: the plan branch moved since your review (another sprint merged into it first). Merge it into this branch (/bp:pr Step 2), run /bp:review, then /bp:pr again — it merges once the review is fresh against the new plan branch." ;;
  esac
}
at_stop() { case "$1" in approve|design|test|done) return 0 ;; esac; return 1; }   # the stages a sprint (or a checkpoint, at design) waits at — on the builder's answer, or for good
mark_launched() {   # mark_launched <stage> — the opening message is the only thing the runner ever sends a session
  upd --arg st "$1" --arg at "$(now)" '.stage=$st | .last_prompt={stage:$st, at:$at} | .nudges += 1'
}

# ── Locking ──────────────────────────────────────────────────────────────────────────────────────────
# The plan's lock, around every state write. A holder is live while its pid runs this script; age alone
# never reclaims. A lock with no pid yet was taken a moment ago — live for a minute, then stale (#8).
holder_live() {   # holder_live <lockdir>
  local pid; pid="$(cat "$1/pid" 2>/dev/null || true)"
  if [ -z "$pid" ]; then [ -z "$(find "$1" -maxdepth 0 -mmin +1 2>/dev/null)" ]; return; fi
  kill -0 "$pid" 2>/dev/null && ps -p "$pid" -o command= 2>/dev/null | grep -q 'plan-execute'
}
take_lock() {
  if mkdir "$LOCK" 2>/dev/null; then echo $$ > "$LOCK/pid"; return 0; fi
  holder_live "$LOCK" && return 1
  local stale; stale="$(cat "$LOCK/pid" 2>/dev/null || true)"
  log "reclaiming a stale lock (pid ${stale:-?})"
  # Remove it only if it's still the one judged stale, then let mkdir decide: of two reclaimers, only
  # one mkdir succeeds, and the loser backs off (#9 of round two).
  [ "$(cat "$LOCK/pid" 2>/dev/null || true)" = "$stale" ] && rm -rf "$LOCK"
  mkdir "$LOCK" 2>/dev/null && echo $$ > "$LOCK/pid"
}
wait_lock() {     # for commands a person runs: wait out a step, then hold the lock or give up
  for _ in $(seq 1 30); do take_lock && break; sleep 0.5; done
  [ "$(cat "$LOCK/pid" 2>/dev/null || true)" = "$$" ] || die "a step is running for plan $PLAN_ID — try again in a minute" 1
  trap release_lock EXIT
}
release_lock() { [ "$(cat "$LOCK/pid" 2>/dev/null || true)" = "$$" ] && rm -rf "$LOCK"; return 0; }
# The checkout claim, held by the plan (its state's stem), not by a process, for as long as the owner's
# session is open — done or stopped included, since that session is left open and may still be working
# there. Another plan takes it over only once that session is gone (#4; #6 of round two) — or, since #120,
# doesn't wait for it at all: claim_checkout returns 2 and the run goes to its own worktree.
# checkout_session <owner-stem> — prints the session that run has open in the checkout, if any: the run's
# own, unless a lane took over the plan's file — then the finished main run's session it inherited
# (.checkout_tmux). A lane or a run in its own worktree (#120) is never in the checkout.
checkout_tmux_of() { jq -r '(.checkout_tmux // (if (.lane or .worktree) then null else .tmux end)) // empty' "$1" 2>/dev/null || true; }
checkout_session() {
  local tm; tm="$(checkout_tmux_of "$1.json")"
  [ -n "$tm" ] && "$TMUX_BIN" has-session -t "=$tm" 2>/dev/null && echo "$tm"
}
checkout_holder() {   # the OTHER plan whose session is open in the checkout (its stem), or nothing
  local o; o="$(cat "$CO_LOCK/owner" 2>/dev/null || true)"
  [ -n "$o" ] && [ "$o" != "$STEM" ] && [ -f "$o.json" ] && checkout_session "$o" >/dev/null && echo "$o"
  return 0
}
claim_checkout() {   # 0 claimed · 1 claimed a moment ago, owner unknown — the next step retries · 2 another plan's session is in it
  if mkdir "$CO_LOCK" 2>/dev/null; then echo "$STEM" > "$CO_LOCK/owner"; return 0; fi
  local o; o="$(cat "$CO_LOCK/owner" 2>/dev/null || true)"
  [ "$o" = "$STEM" ] && return 0
  if [ -n "$o" ] && [ -f "$o.json" ]; then
    local tm; tm="$(checkout_session "$o" || true)"
    if [ -n "$tm" ]; then
      log "$(basename "$o")'s session ($tm) is open in $PROJECT's checkout"
      return 2
    fi
    # Its step may be launching right now — the claim taken, .tmux not written yet. Not abandoned.
    # A live run that started there (a restart, a failed relaunch) still owns it — its branch and work are there.
    if live_status "$o.json" && [ "$(jq -r '.launches // 0' "$o.json")" != 0 ]; then
      log "$(basename "$o")'s run started in $PROJECT's checkout and is still live"; return 2
    fi
    [ -d "$o.json.lock" ] && holder_live "$o.json.lock" && { log "$(basename "$o") is starting in $PROJECT's checkout — the next step retries"; return 1; }
  elif [ -z "$o" ] && [ -z "$(find "$CO_LOCK" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
    return 1                                           # claimed a moment ago, owner not written yet
  fi
  log "taking over the checkout from $(basename "${o:-unknown}")"
  [ "$(cat "$CO_LOCK/owner" 2>/dev/null || true)" = "$o" ] && rm -rf "$CO_LOCK"
  mkdir "$CO_LOCK" 2>/dev/null && echo "$STEM" > "$CO_LOCK/owner"
}

# ── The live session ─────────────────────────────────────────────────────────────────────────────────
alive() { local tm; tm="$(get '.tmux // empty')"; [ -n "$tm" ] && "$TMUX_BIN" has-session -t "=$tm" 2>/dev/null; }
session_state() {   # the hooks' state — but busy if the runner launched it with a prompt after the hooks last reported
  local st at n; st="$(sget '.state // empty')"; at="$(sget '.state_at // 0')"
  n="$(cat "$NUDGED" 2>/dev/null || echo 0)"
  if [ "$n" -gt "$at" ] 2>/dev/null; then echo working; else echo "${st:-idle}"; fi
}
# How the builder reaches the sprint's thread: the Claude app (Remote Control), or tmux (plain).
open_how() {
  if [ "$RC_ON" = 1 ]; then echo "open it in the Claude app"
  else
    local tm; tm="$(get '.tmux // empty')"
    [ -n "$tm" ] || tm="$(printf '%s-plan%s-%s' "${TARGET_REPO##*/}" "$PLAN_ID" "$(get .sprint)" | tr './:' '---')"   # what launch names it
    echo "attach to it with tmux attach -t $tm"
  fi
}

launch() {   # launch [prompt] — start the session, or reopen the recorded one; no prompt opens it quietly
  local sid tm out rc=0 RC_SESSION="" RC_URL=""
  sid="$(get '.session_id // empty')"; [ -n "$sid" ] || sid="$(sget '.session_id // empty')"   # #6
  tm="$(printf '%s-plan%s-%s' "${TARGET_REPO##*/}" "$PLAN_ID" "$(get .sprint)")"
  write_session_files
  # The main thread's permission mode, recorded at init (--mode, from session-self.sh); none recorded → auto.
  local mode; mode="$(get '.permission_mode // empty')"; [ -n "$mode" ] || mode=auto
  # A sprint in a mode that prompts (default) or can't edit (plan) can't run unattended — refuse rather than stall.
  case "$mode" in default|plan) log "the run's mode is $mode — a sprint can't run unattended in it; start it again from a session in auto"; return 1 ;; esac
  upd --arg m "$mode" '.permission_mode=$m'
  [ -n "${1:-}" ] && { touch "$SF.runner"; epoch > "$NUDGED"; }
  local plain=""; [ "$RC_ON" = 1 ] || plain=1
  out="$("$RC_LAUNCH" ${plain:+--plain} ${sid:+--session-id "$sid"} --permission-mode "$mode" --name "$(get .name)" \
         --settings "$SETTINGS" --system-prompt-file "$SPF" ${1:+--task "$1"} "$(workdir)" "$tm" 2>&1)" || rc=$?
  eval "$(printf '%s\n' "$out" | grep -E '^RC_(SESSION|URL|BRANCH|SEEDED)=' || true)"
  # rc-launch renames the session (tmux-forbidden characters → '-') — record the name it used (#2).
  # A non-zero exit can still leave a live session (3: it already existed; 4: no link; 5: the prompt
  # wasn't confirmed) — adopt it rather than lose it (#1).
  if [ -z "$RC_SESSION" ] || ! "$TMUX_BIN" has-session -t "=$RC_SESSION" 2>/dev/null; then
    log "the session didn't come up (rc-launch exit $rc): $(printf '%s' "$out" | tail -3 | tr '\n' ' ')"
    rm -f "$NUDGED" "$SF.runner"
    upd '.launch_fails += 1'
    return 1
  fi
  [ "$rc" = 0 ] || log "rc-launch exit $rc, but the session is up — adopting $RC_SESSION"
  [ -n "$RC_URL" ] || [ -n "$plain" ] || RC_URL="$(get '.url // empty')"   # --plain has no link: never keep an old RC one
  upd --arg tm "$RC_SESSION" --arg url "$RC_URL" --arg plain "$plain" --argjson sid "$( [ -n "$sid" ] && jq -n --arg s "$sid" '$s' || echo null)" \
    '.tmux=$tm | .url=(if $plain != "" then null elif $url == "" then .url else $url end) | .session_id=$sid | .launches += 1 | .launch_fails=0'
  cupd --arg url "$(get '.url // empty')" '.url=$url'
  # Only a confirmed submission makes it busy. Adopted after a non-zero exit, the opening prompt may never
  # have landed — and nothing types into a session, so the caller says so: one "carry on" in its thread starts it.
  if [ "$rc" != 0 ]; then
    rm -f "$NUDGED" "$SF.runner"
    [ -n "${1:-}" ] && log "the session is up but its opening prompt wasn't confirmed — send \"carry on\" in its thread to start it"
    return 3
  fi
  return 0
}

# ── A lane takes over the plan's file when the main run ends ─────────────────────────────────────────
# Resume steps a plan only while its <repo>-<plan>.json is live, and a plan's step is what steps its
# lanes — so when the main run finishes or is stopped with a lane still running, that lane moves into the
# plan's file (the finished run is set aside as .sprint-<n>.json, as init would). The lane keeps its
# worktree, port and session; only its file's name changes. Called holding the main run's lock.
promote_lane() {
  [ "$STATE" = "$MAIN_STATE" ] || return 0
  local lf i ms ct final got=0 MAIN_LOCK="$LOCK"
  # `|| true`: a loop whose last file isn't live returns 1, which set -e would turn into a silent death here.
  final="$(get .status)"; [ "$final" = handover ] && final="$(get '.status_final // "done"')"
  lf="$(lane_files | while read -r f; do live_status "$f" && echo "$f"; done | head -1 || true)"
  if [ -z "$lf" ]; then [ "$(get .status)" = handover ] && upd --arg f "$final" '.status=$f'; return 0; fi
  LOCK="$lf.lock"                                     # take_lock's own stale-reclaim rules, on the lane's lock
  for i in $(seq 1 "${CC_TAKEOVER_TRIES:-60}"); do take_lock && { got=1; break; }; sleep 0.5; done
  if [ "$got" != 1 ]; then
    # Not done/stopped but `handover`: a step skips a done plan file, so the run waits in a status
    # it still steps, and the next step retries the takeover.
    LOCK="$MAIN_LOCK"
    upd --arg f "$final" '.status="handover" | .status_final=$f'
    log "sprint $(jq -r .sprint "$lf")'s lock is busy — the takeover retries on the next step"
    return 0
  fi
  ms="$(jq -r .sprint "$MAIN_STATE")"
  ct="$(checkout_tmux_of "$MAIN_STATE")"
  upd --arg f "$final" '.status=$f | del(.status_final)'
  mv "$MAIN_STATE" "$STEM.sprint-$ms.json" && mv "$lf" "$MAIN_STATE"
  rm -rf "$LOCK"; LOCK="$MAIN_LOCK"
  [ -n "$ct" ] && upd --arg ct "$ct" '.checkout_tmux=$ct'   # the checkout claim keeps watching the session that's in it
  log "sprint $ms ended; lane $(jq -r .sprint "$MAIN_STATE") is now the plan's run (still in its worktree)"
}

# ── The end: the spend read, the run numbers into the PR body, stop supervising ──────────────────────
# Prints one line for the session to say in its thread (the Stop hook shows it): where the run ended.
finish() {
  [ -f "$SF" ] && record_spend
  if is_cp; then   # the checkpoint shape (review-by-policy.md), once — then nothing until the builder answers it
    upd --arg at "$(now)" '.stage="done" | .status="done" | .done_at=$at'
    log "checkpoint $(get .label) written: $(cp_field url)"
    echo "Checkpoint written: $(cp_field title || true) — answer it in the doc. $(cp_field url)"
    return 0
  fi
  local n m S; S="$(stage_vars)" || S=""; n="$(eval "$S"; echo "${STAGE_PR_NUMBER:-}")"; m="$(eval "$S"; echo "${STAGE_PR_STATE:-}")"
  upd --arg at "$(now)" '.stage="done" | .status="done" | .done_at=$at'
  [ -n "$n" ] && report_into_pr "$n"
  case "$m" in   # only a merge into the plan branch is ticked (#149) — say which this is
    merged) m="merged into the plan branch — tell the plan's main thread it's done, and it ticks it" ;;
    open)   m="open, not merged — it needs you (merge it, or say what's wrong here)" ;;
    *)      m="" ;;
  esac
  echo "Sprint done: its PR${n:+ #$n}${m:+ is $m} · \$$(printf '%.2f' "$(get .spend_sprint)") spent.${n:+ https://github.com/$TARGET_REPO/pull/$n}"
  promote_lane
}
report_into_pr() {   # the five numbers, appended to the PR body — never a comment
  local b; b="$(mktemp "${TMPDIR:-/tmp}/pr-body.XXXXXX")"
  gh pr view "$1" -R "$TARGET_REPO" --json body --jq .body > "$b" 2>/dev/null || { rm -f "$b"; return 0; }
  grep -q '^### Run numbers' "$b" && { rm -f "$b"; return 0; }
  python3 -I - "$STATE" >> "$b" <<'PY'
import json, sys
from datetime import datetime
s = json.load(open(sys.argv[1]))
f = lambda t: datetime.strptime(t, "%Y-%m-%dT%H:%M:%SZ")
mins = int((f(s["done_at"]) - f(s["created_at"])).total_seconds() // 60)
print(f"\n### Run numbers — `/bp:build-plan`, live session\n")
print(f"- **Wall-clock:** {mins // 60}h {mins % 60}m from execute to this PR")
print(f"- **Dollars:** ${s['spend_sprint']:.2f}")
print(f"- **Interruptions:** {s.get('asks', 0)} questions the builder answered in the sprint's thread")
print(f"- **Idle cost:** $0.00 — an idle session spends nothing; nothing typed into it, {s['nudges']} opening prompts")
print(f"- **Survived:** {max(s['launches'] - 1, 0)} reopenings of the same session")
PY
  gh pr edit "$1" -R "$TARGET_REPO" --body-file "$b" >/dev/null 2>&1 || true
  rm -f "$b"
}

# ── Lanes ────────────────────────────────────────────────────────────────────────────────────────────
run_alive() { local tm; tm="$(jq -r '.tmux // empty' "$1" 2>/dev/null)"; [ -n "$tm" ] && "$TMUX_BIN" has-session -t "=$tm" 2>/dev/null; }
run_file()  {   # run_file <sprint> — the state file holding that sprint (the main run's, else its lane's)
  if [ -f "$MAIN_STATE" ] && [ "$(jq -r .sprint "$MAIN_STATE")" = "$1" ]; then echo "$MAIN_STATE"; else echo "$STEM.lane.$1.json"; fi
}
# A main run that ended while its lane's lock was busy waits in `handover`. Resume steps runs by sprint, which
# never promotes — so it retries the takeover first, under the main run's lock, and nothing else.
retry_handover() {
  [ "$STATE" = "$MAIN_STATE" ] && [ "$(jq -r .status "$MAIN_STATE" 2>/dev/null)" = handover ] || return 0
  wait_lock; promote_lane; release_lock; trap - EXIT; return 0
}
# Live is `ready`. A run the runner left `stuck` or `capped` before plan 3 is live too (its session may still be
# open in the checkout) — the next step makes it `ready`; nothing writes either status any more.
live_status() { case "$(jq -r .status "$1" 2>/dev/null)" in ready|stuck|capped) return 0 ;; esac; return 1; }
lane_files()  { ls -1 "$STEM".lane.*.json 2>/dev/null | grep -E '\.lane\.([0-9]+|p[0-9a-z]+)\.json$' || true; }   # a planning lane is .lane.p<label>.json until its rekey
live_runs()   { { [ -f "$MAIN_STATE" ] && echo "$MAIN_STATE"; lane_files; } | while read -r f; do live_status "$f" && echo "$f"; done || true; }   # empty is an answer, not a failure (set -e, pipefail)
port_taken() {   # port_taken <port> — another lane of any plan holds it, or something listens there
  local p="$1"
  if [ -n "$PORT_BUSY" ]; then "$PORT_BUSY" "$p" && return 0
  elif command -v lsof >/dev/null 2>&1 && lsof -nP -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1; then return 0; fi
  for f in "$STATE_DIR"/*.json; do   # every live run of every plan — a lane that took over a plan's file keeps its port
    [ -f "$f" ] && live_status "$f" && [ "$(jq -r '.port // empty' "$f" 2>/dev/null)" = "$p" ] && return 0
  done
  return 1
}
pick_port() { local p="$PORT_FIRST"; while port_taken "$p"; do p=$((p + 1)); done; echo "$p"; }
# Picking a port and recording it, under one machine-wide lock — two plans' steps can run at once,
# and pick_port only sees ports already written to a state file. A lock older than a minute is stale.
PORT_LOCK="$STATE_DIR/.port.lock"
port_lock()   { local i; for i in $(seq 1 40); do mkdir "$PORT_LOCK" 2>/dev/null && return 0
                  [ -n "$(find "$PORT_LOCK" -maxdepth 0 -mmin +1 2>/dev/null)" ] && rm -rf "$PORT_LOCK"; sleep 0.25; done; return 1; }
port_unlock() { rm -rf "$PORT_LOCK"; }
# The plan branch, refreshed once before a lane forks: main merged in on a detached worktree, pushed — the
# same move /bp:issue-start makes, done here so lanes themselves never push the plan branch. Prints the plan
# branch's name; non-zero (nothing pushed, nothing left behind) on a conflict or a missing branch.
refresh_plan_branch() {
  [ -n "$REFRESH" ] && { "$REFRESH" "$TARGET_PATH" "$PLAN_ID"; return; }
  local pb tmp rc=0
  # Under the plan's merge lock (plan-lock.sh): a push here between a merge's base check and its merge
  # would put main's changes under a review that never saw them. Fetched inside it, so a merge that
  # landed while we waited is the tip we build on.
  . "$DIR/plan-lock.sh"
  plan_lock_take "$TARGET_PATH" "$PLAN_ID" 120 "refresh for a lane" \
    || { echo "plan-execute: plan $PLAN_ID's branch is being merged ($(plan_lock_owner)) — start the lane again in a minute" >&2; return 1; }
  git -C "$TARGET_PATH" fetch -q origin || { plan_lock_release; return 1; }
  pb="$(plan_branch)"
  [ -n "$pb" ] || { plan_lock_release; echo "plan-execute: origin has no $(plan_branch_name "$PLAN_ID" '*') branch — /bp:build-plan $PROJECT $PLAN_ID offers to recreate it" >&2; return 1; }
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/plan-refresh.XXXXXX")/wt"
  git -C "$TARGET_PATH" worktree add -q --detach "$tmp" "origin/$pb" \
    || { rm -rf "$(dirname "$tmp")"; git -C "$TARGET_PATH" worktree prune 2>/dev/null || true; plan_lock_release; return 1; }
  if git -C "$tmp" merge -q --no-edit origin/main >/dev/null 2>&1; then
    [ "$(git -C "$tmp" rev-parse HEAD)" = "$(git -C "$tmp" rev-parse "origin/$pb")" ] \
      || git -C "$tmp" push -q origin "HEAD:refs/heads/$pb" || rc=1
  else
    git -C "$tmp" merge --abort 2>/dev/null || true
    echo "plan-execute: merging main into $pb conflicts — resolve it by hand (/bp:issue-start's refresh), then start the lane" >&2; rc=1
  fi
  git -C "$TARGET_PATH" worktree remove --force "$tmp" 2>/dev/null || true
  rm -rf "$(dirname "$tmp")"
  plan_lock_release
  [ "$rc" = 0 ] && echo "$pb"
  return "$rc"
}
lane_worktree() {   # lane_worktree <sprint> — create (or find) the lane's worktree; prints "<path>\t<WT_MIG>"
  # A worktree deleted without `git worktree remove` (rm -rf) is still registered until pruned, and
  # worktree-create would hand back its vanished path — prune first so it's cut again.
  git -C "$TARGET_PATH" worktree prune 2>/dev/null || true
  local out WT_PATH="" WT_MIG=""; out="$("$WT_CREATE" --issue "$PROJECT" "$1" 2>&1)" || { case $? in
      4) ;;   # already checked out somewhere — a worktree for it exists; take it below
      *) echo "plan-execute: couldn't create the lane's worktree: $(printf '%s' "$out" | tail -2 | tr '\n' ' ')" >&2; return 1 ;;
    esac; }
  eval "$(printf '%s\n' "$out" | grep -E '^WT_(PATH|MIG)=' || true)"
  [ -n "${WT_PATH:-}" ] || { out="$("$WT_CREATE" --find "$PROJECT" "$1" 2>/dev/null)" && eval "$(printf '%s\n' "$out" | grep -E '^WT_PATH=')"; }
  [ -n "${WT_PATH:-}" ] && [ -d "$WT_PATH" ] || { echo "plan-execute: no worktree for #$1" >&2; return 1; }
  printf '%s\t%s\n' "$WT_PATH" "${WT_MIG:-unknown}"
}
# ── A plan's main run in its own worktree (#120) ─────────────────────────────────────────────────────
# Another plan's session holds the checkout, so this run doesn't wait for it: it takes a worktree of its
# own — a sprint's cut from its plan branch by worktree-create (as a lane's is), a checkpoint's a detached
# checkout of the plan branch — and a port from the lane range (a checkpoint runs no dev server). It stays
# there for the whole run; it is still the plan's MAIN run, not a lane: no CC_LANE, so its /bp:issue-start
# refreshes the plan branch itself. Records .worktree/.port/.migrations, under the run's lock.
plan_branch() { plan_branch_ref "$TARGET_PATH" "$PLAN_ID"; }   # plan-branch.sh
cp_worktree() {   # prints the checkpoint's (or planning run's) worktree path, creating it detached at the plan branch
  [ -n "${CC_CP_WORKTREE:-}" ] && { "$CC_CP_WORKTREE" "$PROJECT" "$PLAN_ID" "$(is_planning && get .sprint || get .label)"; return; }   # a planning run's key, as init passes it
  detached_worktree "$(get .sprint)"
}
detached_worktree() {   # detached_worktree <c<label>|p<label>> — a checkout of the plan branch's tip, no branch of its own
  local parent wt pb
  parent="${TARGET_WORKTREE_PARENT:-$(dirname "$TARGET_PATH")/$(basename "$TARGET_PATH")-worktrees}"
  wt="$parent/${TARGET_REPO##*/}-plan$PLAN_ID-$1"
  git -C "$TARGET_PATH" worktree prune 2>/dev/null || true
  git -C "$TARGET_PATH" fetch -q origin 2>/dev/null || true
  pb="$(plan_branch)"; [ -n "$pb" ] || { echo "plan-execute: origin has no $(plan_branch_name "$PLAN_ID" '*') branch" >&2; return 1; }
  if [ -d "$wt" ]; then   # run again under the same label: the plan branch's tip now, not the last run's
    git -C "$wt" checkout -q --detach "origin/$pb" >/dev/null 2>&1 \
      || { git -C "$TARGET_PATH" worktree remove --force "$wt" 2>/dev/null || rm -rf "$wt"; git -C "$TARGET_PATH" worktree prune 2>/dev/null || true
           git -C "$TARGET_PATH" worktree add -q --detach "$wt" "origin/$pb" >&2 || return 1; }
  else
    mkdir -p "$parent"
    git -C "$TARGET_PATH" worktree add -q --detach "$wt" "origin/$pb" >&2 || return 1
  fi
  echo "$wt"
}
own_worktree() {   # own_worktree <why> — for the log
  local WTM wt mig=none port=""
  if is_cp || is_planning; then   # a planning run's /bp:issue-start branches in place from the detached tip
    wt="$(cp_worktree)" || return 1
    is_cp && rm -f "$wt/tmp/checkpoints/plan-$PLAN_ID-$(get .label).md"   # an earlier run's receipt is never this run's
  else
    # First cut: refresh the plan branch here, as a lane's init does — the session's /bp:issue-start refresh
    # refuses a tree the worktree's planted symlinks make look dirty. A conflict is the session's to raise.
    if [ -z "$(get '.worktree // empty')" ]; then
      if refresh_plan_branch >/dev/null; then upd '.refresh="ok"'
      else upd '.refresh="failed"'; log "warning: the plan branch couldn't be refreshed before the worktree was cut — the session is told to"; fi
    fi
    WTM="$(lane_worktree "$(get .sprint)")" || return 1
    wt="${WTM%%$'\t'*}"; mig="${WTM#*$'\t'}"
    # The sprint's branch checked out in the main checkout (started there by hand): that's not a worktree of its own.
    [ "$(cd "$wt" && pwd -P)" != "$(cd "$TARGET_PATH" && pwd -P)" ] || { log "#$(get .sprint)'s branch is checked out in $PROJECT's main checkout — not a worktree of its own"; return 1; }
    port="$(get '.port // empty')"
  fi
  if [ -z "$port" ] && ! is_cp; then
    port_lock || { log "the port lock is busy — the next step retries"; return 1; }
    port="$(pick_port)"
  fi
  upd --arg wt "$wt" --arg mig "$mig" --arg port "$port" \
    '.worktree=$wt | .migrations=$mig | (if $port == "" then . else .port=($port|tonumber) end)'
  port_unlock
  log "in its own worktree: $wt${port:+, dev port $port} — $1"
  [ "$mig" = none ] || lane_mig_note "$mig"
}
# Every live run on this machine, of every plan of every project: "<project> plan <id> #<sprint>" per line.
# `machine_runs other` leaves out this plan's own runs.
machine_runs() {
  local f
  for f in "$STATE_DIR"/*.json; do
    [ -f "$f" ] || continue
    [ "${1:-}" = other ] && case "$f" in "$STEM".*) continue ;; esac
    case "$f" in *.sprint-*.json|*.session.json|*.control.json|*.settings.json) continue ;; esac
    live_status "$f" && jq -r '"\(.project) plan \(.plan_id) #\(.sprint)"' "$f" 2>/dev/null
  done
  return 0
}
machine_summary() {   # "3 live runs — a plan 1 #5, b plan 2 #9" (empty when none)
  local r n; r="$(machine_runs "${1:-}")"; [ -n "$r" ] || return 0
  n="$(printf '%s\n' "$r" | grep -c .)"
  echo "$n live run$([ "$n" = 1 ] || echo s) — $(printf '%s\n' "$r" | paste -sd, - | sed 's/,/, /g')"
}

lane_mig_note() {   # lane_mig_note <WT_MIG> — db-sync.md: a worktree's pending migrations are surfaced, never applied here
  case "$1" in
    pending|unknown) log "warning: the run's worktree has $( [ "$1" = pending ] && echo 'unapplied migrations' || echo 'a migration state that could not be read') — its session is told to check (scripts/lib/migrations.sh check) and ask before applying" ;;
  esac
}

# Session files by the run's KEY: its sprint number, or for a planning run the p<label> it launched under —
# kept after `rekey`, because the live session's hooks were started with those paths (#152).
[ -f "$STATE" ] && sprint_files "$(get '.key // .sprint')"

case "$CMD" in
init)
  case "${MODE:-auto}" in default|plan) die "a sprint can't run unattended in $MODE mode — start it from a session in auto (Shift+Tab)" 2 ;; esac
  KIND=sprint
  if [ -n "$CHECKPOINT" ]; then
    [ $# -eq 0 ] && [ -n "$CP_TITLE" ] || die "a checkpoint is: init --checkpoint <label> --title <name>"
    KIND=checkpoint; SPRINT="c$CHECKPOINT"
  elif [ -n "$PLANNING" ]; then   # an unfiled sprint: its session files it and plans it, then `rekey` makes it the sprint's run
    [ $# -eq 0 ] && [ -n "$CP_TITLE" ] || die "a planning run is: init --planning <label> --title <name>"
    KIND=planning; SPRINT="p$PLANNING"
  else
    [ $# -eq 1 ] || usage
    SPRINT="$1"; case "$SPRINT" in ''|*[!0-9]*) die "sprint issue must be a number";; esac
  fi
  mkdir -p "$STATE_DIR"
  LANE=false
  # A finished main run with a lane still live: the lane takes the plan's file first (a state written
  # before promotion existed), so the checks below see every live run.
  if [ -f "$MAIN_STATE" ] && ! live_status "$MAIN_STATE" && [ -n "$(live_runs)" ]; then wait_lock; promote_lane; release_lock; trap - EXIT; fi
  if [ "$KIND" = checkpoint ] && [ -n "$(live_runs)" ]; then
    die "plan $PLAN_ID has a live run (sprint $(jq -r .sprint "$(live_runs | head -1)")) — a checkpoint runs on its own, once the sprints before it are done" 1
  fi
  if [ -n "$(live_runs)" ]; then
    # A sprint is running. Another starts only as a lane: one the plan names as parallel with every
    # sprint now running, under the lane cap. Anything else is refused as it always was.
    MS="$(jq -r .sprint "$MAIN_STATE")"
    [ "$MS" = "$SPRINT" ] && live_status "$MAIN_STATE" && die "sprint $SPRINT is already the plan's live run (status $(jq -r .status "$MAIN_STATE"))" 1
    [ -f "$STEM.lane.$SPRINT.json" ] && live_status "$STEM.lane.$SPRINT.json" && die "sprint $SPRINT is already running as a lane" 1
    for f in $(live_runs); do
      LS="$(jq -r .sprint "$f")"
      case ",$PARALLEL_WITH," in *",$LS,"*) ;; *)
        die "plan $PLAN_ID already has a live run (sprint $LS, status $(jq -r .status "$f")) — one sprint per plan at a time, unless the plan names them as parallel" 1 ;;
      esac
    done
    [ "$(live_runs | grep -c .)" -lt "$LANES_MAX" ] \
      || die "plan $PLAN_ID already runs $LANES_MAX sprints at once (the lane cap, CC_PLAN_LANES)" 1
    LANE=true; STATE="$STEM.lane.$SPRINT.json"; LOCK="$STATE.lock"
    [ -e "$STATE" ] && { mv "$STATE" "$STEM.sprint-$SPRINT.json"; log "set aside sprint $SPRINT's finished lane run"; }
  elif [ -e "$MAIN_STATE" ]; then
    # A finished main run (done or stopped) is set aside under its sprint's number so the plan's next
    # sprint can start; its session files are already its own (.s<sprint>.*).
    OLDS="$(get .sprint)"; mv "$MAIN_STATE" "$STEM.sprint-$OLDS.json"; log "set aside the finished run of sprint $OLDS"
  fi
  # Other plans' runs live on this machine: named, never refused — a person starts every run (#120).
  MACHINE="$(machine_summary other)"
  [ -z "$MACHINE" ] || log "warning: $MACHINE already on this machine — starting this one anyway"
  if [ "$LANE" = true ]; then
    # Fork the lane: refresh the plan branch once (main merged in, pushed), then cut the lane's worktree
    # from it. Done here, while a person is at /bp:build-plan, so a conflict reaches them.
    PB="$(refresh_plan_branch)" || die "the plan branch couldn't be refreshed — no lane started" 1
    if [ "$KIND" = planning ]; then   # no issue, so no branch yet: a detached checkout of the refreshed tip
      if [ -n "${CC_CP_WORKTREE:-}" ]; then WT="$("$CC_CP_WORKTREE" "$PROJECT" "$PLAN_ID" "$SPRINT")"   # the smoke test's seam
      else WT="$(detached_worktree "$SPRINT")"; fi
      [ -n "$WT" ] || die "no lane started" 1; MIG=none
    else
      WTM="$(lane_worktree "$SPRINT")" || die "no lane started" 1
      WT="${WTM%%$'\t'*}"; MIG="${WTM#*$'\t'}"
    fi
    PORT="$(pick_port)"
    SHARED_DB="$(jq -r '.migrations.scope // empty' <<<"$("$DIR/target.sh" --json "$PROJECT" 2>/dev/null || echo '{}')")"
  fi
  if [ "$KIND" = checkpoint ] || [ "$KIND" = planning ]; then
    TITLE="$(printf '%s' "$CP_TITLE" | sed -E 's/[^A-Za-z0-9 ·#.,:_-]+/ /g; s/ +/ /g' | cut -c1-60)"
    NAME="$(run_name "$CHECKPOINT$PLANNING" "$TITLE")"   # one of the two is set; the name stays when `rekey` gives a planning run its number
    SJSON="$(jq -n --arg s "$SPRINT" '$s')"
  else
    RAW="$(gh issue view "$SPRINT" -R "$TARGET_REPO" --json title --jq .title 2>/dev/null || echo "sprint")"
    # The label: the plan line's (--label), else the issue title's `Sprint <label>:` prefix, else — last resort,
    # and said so — the issue number.
    [ -n "$LABEL" ] || LABEL="$(printf '%s' "$RAW" | sed -nE 's/^Sprint ([0-9][0-9a-z]*):.*/\1/p')"
    [ -n "$LABEL" ] || { LABEL="#$SPRINT"; log "warning: no sprint label (pass --label, or title the issue 'Sprint <label>: …') — naming it by its issue number"; }
    TITLE="$(printf '%s' "$RAW" | sed -E 's/^Sprint [0-9a-z]+: *//; s/[^A-Za-z0-9 ·#.,:_-]+/ /g; s/ +/ /g' | cut -c1-60)"
    NAME="$(run_name "$LABEL" "$TITLE")"
    SJSON="$SPRINT"
  fi
  # The plan's own preview (#114): ensured by a main run, named for a lane (the main run made it). A
  # project without an environments block gets PLAN_ENV=none and no URL; a failure is a warning only.
  PREVIEW=""; PLAN_ENV_URL=""
  PREVIEW_OK=true
  if [ "$LANE" = true ]; then ENV_OUT="$("$PLAN_ENV" "$PROJECT" "$PLAN_ID" name 2>/dev/null || true)"
  elif ! ENV_OUT="$("$PLAN_ENV" "$PROJECT" "$PLAN_ID" ensure 2>"$STATE_DIR/.plan-env.$$.err")"; then
    # It may well exist from an earlier ensure — keep its URL (the name needs no cloud call), flagged unchecked.
    log "warning: the plan's preview couldn't be ensured — the sprint runs on, its URL unchecked: $(tail -1 "$STATE_DIR/.plan-env.$$.err" 2>/dev/null)"
    ENV_OUT="$("$PLAN_ENV" "$PROJECT" "$PLAN_ID" name 2>/dev/null || true)"; PREVIEW_OK=false
  fi
  rm -f "$STATE_DIR/.plan-env.$$.err"
  case "$ENV_OUT" in *PLAN_ENV=cloudflare-d1*) eval "$(printf '%s\n' "$ENV_OUT" | grep -E '^PLAN_ENV_URL=')"; PREVIEW="$PLAN_ENV_URL" ;; esac
  jq -n --arg repo "$TARGET_REPO" --arg p "$PROJECT" --argjson id "$PLAN_ID" --argjson s "$SJSON" \
        --arg name "$NAME" --arg at "$(now)" --arg kind "$KIND" --arg label "$CHECKPOINT" --arg plabel "$PLANNING" --arg title "$TITLE" --arg pv "$PREVIEW" --argjson pvok "$PREVIEW_OK" \
        --arg mode "${MODE:-auto}" '{
    repo:$repo, project:$p, plan_id:$id, sprint:$s, kind:$kind, name:$name, stage:"start", status:"ready",
    session_id:null, tmux:null, url:null, last_prompt:null, permission_mode:$mode,
    spend_sprint:0, spend_base:0, last_cost:0, cost_sid:null, launch_fails:0, asks:0, nudges:0, launches:0,
    created_at:$at, done_at:null }
    + (if $kind == "checkpoint" then {label:$label, title:$title} else {} end)
    + (if $kind == "planning" then {label:$plabel, title:$title, key:$s} else {} end)
    + (if $pv != "" then {preview_url:$pv, preview_ok:$pvok} else {} end)' > "$STATE.new"
  # A checkpoint run again (re-planned, or its doc removed) must not read an earlier run's receipt as done —
  # cleared before the state is published, so no step can see the new run beside the old receipt.
  if [ "$KIND" = checkpoint ]; then
    OLD_RCPT="$TARGET_PATH/tmp/checkpoints/plan-$PLAN_ID-$CHECKPOINT.md"
    [ -e "$OLD_RCPT" ] && { rm -f "$OLD_RCPT"; log "cleared an earlier run's checkpoint receipt"; }
  fi
  if [ "$LANE" = true ]; then   # the lane fields land with the file, in one mv — a step can never see a lane without them
    jq --arg wt "$WT" --argjson port "$PORT" --arg pb "$PB" --arg mig "$MIG" \
      '.lane=true | .worktree=$wt | .port=$port | .plan_branch=$pb | .migrations=$mig' "$STATE.new" > "$STATE.new2" && mv "$STATE.new2" "$STATE.new"
  fi
  mv "$STATE.new" "$STATE"
  # A planning line run again must not read an earlier run's note as its approval stop (as a checkpoint's receipt).
  if [ "$KIND" = planning ] && [ -e "$(run_receipt plan-note)" ]; then unlink "$(run_receipt plan-note)"; log "cleared an earlier run's plan-note"; fi
  if [ "$LANE" = true ]; then
    log "lane: sprint $SPRINT in $WT, dev port $PORT, cut from $PB"
    lane_mig_note "$MIG"
    [ "$SHARED_DB" = repo ] && log "warning: $PROJECT's dev database is shared across worktrees (migrations scope=repo) — this lane shares it with the other; a migration in one reaches both"
  fi
  sprint_files "$SPRINT"
  # A checkpoint run again (re-planned, or its doc removed) must not read an earlier run's receipt as done.
  jq -n '{state:null, state_at:0, last_human_at:0, cost:0}' > "$SF"
  jq -n --arg name "$NAME" '{name:$name, url:null}' > "$CTL"
  log "state written: $STATE"; echo "$STATE"
  ;;

machine)   # read-only: who holds the checkout, and every live run on the machine — for /bp:build-plan
  H="$(checkout_holder)"
  printf 'CHECKOUT_HELD_BY=%q\n' "$( [ -n "$H" ] && jq -r '"\(.project) plan \(.plan_id) #\(.sprint)"' "$H.json" 2>/dev/null || true)"
  printf 'LIVE_RUNS=%q\n' "$(machine_runs | grep -c . || true)"
  printf 'LIVE_SUMMARY=%q\n' "$(machine_summary)"
  ;;

status)
  [ -f "$STATE" ] || die "no state for $PROJECT plan $PLAN_ID${SPRINT_SEL:+ sprint $SPRINT_SEL}" 1
  OUT="$(jq -s '.[0] as $r | $r + {session: (.[1] // {})} | {name,sprint,kind:(.kind // "sprint"),stage,status,url,tmux,preview_url,permission_mode,spend_sprint,asks,nudges,launches,session:(.session|{state,cost})}
                + (if $r.lane then {lane:true, worktree:$r.worktree, port:$r.port} elif $r.worktree then {worktree:$r.worktree, port:$r.port} else {} end)' \
    "$STATE" "$SF" 2>/dev/null || jq '{name,sprint,stage,status,url,tmux}' "$STATE")"
  if [ -z "$SPRINT_SEL" ] && [ -n "$(lane_files)" ]; then   # the main run's status names its lanes; one sprint prints as before
    OUT="$(jq --argjson l "$(lane_files | while read -r f; do jq '{sprint,name,stage,status,url,tmux,worktree,port}' "$f"; done | jq -s .)" '. + {lanes:$l}' <<<"$OUT")"
  fi
  printf '%s\n' "$OUT"
  ;;

stop)
  [ -f "$STATE" ] || die "no state for $PROJECT plan $PLAN_ID" 1
  wait_lock
  upd --arg at "$(now)" '.status="stopped" | .done_at=$at'
  log "stopped; the session stays open for you"
  promote_lane
  ;;

stage)   # read-only and lock-free — the sprint's Stop hook asks it at every turn's end (#127)
  # A run that isn't supervised any more — stopped by the builder, or a finished sprint's file set aside by the next
  # one's init — is `unsupervised`: the hook stands down quietly, nothing reported, nothing driven.
  if [ ! -f "$STATE" ] || [ "$(get .sprint)" != "${SPRINT_SEL:-$(get .sprint)}" ] || [ "$(get .status)" = stopped ]; then
    jq -n '{stage:"unsupervised", sig:"", at_stop:false, prompt:""}'; exit 0
  fi
  if [ "${1:-}" = --cache ]; then derive_stage cache; else derive_stage; fi
  jq -n --arg st "$DERIVED" --arg sig "$(stage_sig)" --arg p "$( [ "$DERIVED" = unknown ] || stage_prompt "$DERIVED")" \
    --argjson stop "$(at_stop "$DERIVED" && echo true || echo false)" '{stage:$st, sig:$sig, at_stop:$stop, prompt:$p}'
  ;;

finish)   # the Stop hook at `done`: the same finish a step does — the spend read, the run numbers into the PR
  # body, supervision over — without waiting for a step. Under the plan's lock. Prints the line the hook shows.
  [ -f "$STATE" ] && [ -n "$SPRINT_SEL" ] || die "finish needs --sprint <n> of a live run" 2
  wait_lock
  case "$(get .status)" in done|stopped) exit 0 ;; esac
  derive_stage; [ "$DERIVED" = done ] || die "finish, but the receipts say $DERIVED" 1
  step_log done "the session reached its end — finishing"; finish
  ;;

rekey)   # rekey --sprint p<label> --to <issue> — the planning run's approval came: it is now that sprint's run
  # The same session, link and session files carry on — the files stay under the run's key (p<label>), because the
  # live session's hooks were started with those paths; only the issue number the run answers to changes (#152).
  [ -n "$SPRINT_SEL" ] && [ -n "$REKEY_TO" ] || die "rekey needs --sprint p<label> of a live planning run and --to <issue>" 2
  if [ ! -f "$STATE" ]; then   # run again after it took: the run now answers to its number, its key still p<label>
    for f in "$MAIN_STATE" $(lane_files); do
      [ -f "$f" ] && [ "$(jq -r '.key // empty' "$f")" = "$SPRINT_SEL" ] && [ "$(jq -r .sprint "$f")" = "$REKEY_TO" ] \
        && { echo "already sprint #$REKEY_TO. Write tmp/runs/$REKEY_TO.approved (if it isn't) and carry on to the build."; exit 0; }
    done
    die "rekey needs --sprint p<label> of a live planning run and --to <issue>" 2
  fi
  if [ "$(get '.kind // "sprint"')" != planning ]; then
    [ "$(get .sprint)" = "$REKEY_TO" ] && { echo "already sprint #$REKEY_TO"; exit 0; }
    die "sprint $SPRINT_SEL isn't a planning run" 1
  fi
  [ -e "$STEM.lane.$REKEY_TO.json" ] && live_status "$STEM.lane.$REKEY_TO.json" && die "sprint $REKEY_TO already has a live run" 1
  [ "$STATE" != "$MAIN_STATE" ] && [ -f "$MAIN_STATE" ] && [ "$(jq -r .sprint "$MAIN_STATE")" = "$REKEY_TO" ] && live_status "$MAIN_STATE" \
    && die "sprint $REKEY_TO is the plan's live main run — a planning lane can't take its number" 1
  LBL="$(gh issue view "$REKEY_TO" -R "$TARGET_REPO" --json labels --jq "[.labels[].name] | index(\"plan-$PLAN_ID\") // \"no\"" 2>/dev/null || echo no)"
  [ "$LBL" != no ] || die "#$REKEY_TO isn't labelled plan-$PLAN_ID — record and label it in the plan first" 1
  wait_lock
  upd --argjson n "$REKEY_TO" '.sprint=$n | .kind="sprint" | .planned_as=.label'
  cupd --arg n "$REKEY_TO" '.sprint=$n | .kind="sprint"'
  if [ "$STATE" != "$MAIN_STATE" ]; then   # a lane's file is named by its sprint
    NEWSTATE="$STEM.lane.$REKEY_TO.json"
    [ -e "$NEWSTATE" ] && { mv "$NEWSTATE" "$STEM.sprint-$REKEY_TO.json"; [ -f "${NEWSTATE%.json}.log" ] && mv "${NEWSTATE%.json}.log" "$STEM.sprint-$REKEY_TO.log"; log "set aside sprint $REKEY_TO's finished lane run"; }   # as init does
    mv "$STATE" "$NEWSTATE"; [ -f "${STATE%.json}.log" ] && mv "${STATE%.json}.log" "${NEWSTATE%.json}.log"
    release_lock; trap - EXIT; STATE="$NEWSTATE"; LOCK="$STATE.lock"; LOGFILE="${STATE%.json}.log"
  fi
  log "planning run $SPRINT_SEL is now sprint #$REKEY_TO's run — same session, same link"
  echo "Now sprint #$REKEY_TO. Write tmp/runs/$REKEY_TO.approved and carry on to the build."
  ;;

merged)   # merged --sprint <n>[,<n>…] — the tick's gate: is each sprint's PR merged INTO THE PLAN BRANCH?
  # Read from GitHub by the branch's {number}- prefix, so it answers for a run set aside, or one never supervised.
  # One fetch and one listing for any number of sprints (/bp:build-plan's catch-up asks about every unticked line).
  # Printed: `MERGED <pr>` | `OPEN <pr>` | `NONE` for one sprint; `<n> MERGED <pr>` … per line for several.
  [ -n "${MERGED_LIST:=${SPRINT_SEL:-$*}}" ] && [[ "$MERGED_LIST" =~ ^[0-9]+(,[0-9]+)*$ ]] || die "merged needs --sprint <issue number>[,<n>…]" 2
  git -C "$TARGET_PATH" fetch -q origin 2>/dev/null || true
  PB="${CC_PLAN_BRANCH_NAME:-$(plan_branch)}"   # the env: the smoke test's seam
  ALL=""
  if [ -n "$PB" ]; then
    ALL="$(gh pr list -R "$TARGET_REPO" --base "$PB" --state all --limit 1000 --json number,headRefName,state \
           --jq '.[] | "\(.headRefName) \(.state) \(.number)"')" || die "GitHub couldn't be asked — never guess merged" 2
  fi
  MANY=false; case "$MERGED_LIST" in *,*) MANY=true ;; esac
  for N in $(printf '%s' "$MERGED_LIST" | tr ',' ' '); do
    HITS="$(printf '%s\n' "$ALL" | grep -E "^$N-[^ ]* " || true)"
    R="$(printf '%s\n' "$HITS" | awk '$2 == "MERGED" {print "MERGED " $3; exit}')"
    [ -n "$R" ] || R="$(printf '%s\n' "$HITS" | awk '$2 == "OPEN" {print "OPEN " $3; exit}')"
    [ -n "$R" ] || R="NONE"
    if [ "$MANY" = true ]; then echo "$N $R"; else echo "$R"; fi
  done
  ;;

resume)   # /bp:build-plan run again: every live run stepped — a dead session reopened under its recorded id
  # (same link), a live one left alone. A done or stopped run isn't live, so it's never relaunched.
  retry_handover
  RUNS="$(live_runs)"
  [ -n "$RUNS" ] || { echo "RESUME none"; exit 0; }
  printf '%s\n' "$RUNS" | while read -r f; do
    sp="$(jq -r .sprint "$f")"
    if run_alive "$f"; then echo "RESUME $sp running $(jq -r 'if (.url // "") != "" then .url else "tmux attach -t " + (.tmux // "?") end' "$f")"; continue; fi
    "$0" "$PROJECT" "$PLAN_ID" step --sprint "$sp" >/dev/null 2>&1 || true
    f="$(run_file "$sp")"
    if run_alive "$f"; then echo "RESUME $sp reopened $(jq -r 'if (.url // "") != "" then .url else "tmux attach -t " + (.tmux // "?") end' "$f")"
    elif ! live_status "$f"; then echo "RESUME $sp finished $(jq -r .status "$f" 2>/dev/null)"
    else echo "RESUME $sp failed $(tail -1 "${f%.json}.log" 2>/dev/null)"; fi
  done
  ;;

step)
  # Without --sprint: each live lane first, each in its own process under its own lock, then the main run.
  if [ -z "$SPRINT_SEL" ]; then
    for f in $(lane_files); do
      live_status "$f" || continue
      "$0" "$PROJECT" "$PLAN_ID" step --sprint "$(jq -r .sprint "$f")" || log "lane $(jq -r .sprint "$f"): step failed"
    done
  fi
  [ -f "$STATE" ] || step_exit no-state "no state for $PROJECT plan $PLAN_ID${SPRINT_SEL:+ sprint $SPRINT_SEL}" 1
  take_lock || step_exit in-flight "a step is in flight — nothing to do"
  trap release_lock EXIT
  case "$(get .status)" in done|stopped|handover) step_log "$(get .status)" "not supervised any more"; promote_lane; exit 0 ;; esac   # handover: a takeover that found the lane's lock busy retries here
  OLDST="$(get .status)"; case "$OLDST" in stuck|capped) upd '.status="ready" | del(.stuck_at, .caps)'; log "a $OLDST run from before plan 3 is ready again" ;; esac
  [ -f "$SF" ] && [ -f "$CTL" ] || step_exit no-session-files "no session files for sprint $(get .sprint) ($SS.*)" 1

  # 1. No live session — start it, or reopen the recorded one (a restart, a crash, a closed pane).
  if ! alive; then
    if [ "$(get '.lane // false')" = true ]; then   # a lane works in its own worktree — never the checkout's claim
      if [ ! -d "$(workdir)" ]; then                 # cleaned up under it: cut it again (no refresh — the branch exists)
        if is_planning; then   # no issue, so no branch: a detached checkout again, as init cut it
          WT="$(cp_worktree)" && [ -n "$WT" ] || step_exit no-worktree "the planning lane's worktree is gone and couldn't be recreated — the next step retries"
          upd --arg wt "$WT" '.worktree=$wt | .migrations="none"'
        else
          WTM="$(lane_worktree "$(get .sprint)")" || step_exit no-worktree "the lane's worktree is gone and couldn't be recreated — the next step retries"
          upd --arg wt "${WTM%%$'\t'*}" --arg mig "${WTM#*$'\t'}" '.worktree=$wt | .migrations=$mig'; lane_mig_note "$(get .migrations)"
        fi
      fi
    elif [ -n "$(get '.worktree // empty')" ]; then  # a main run in its own worktree stays there, checkout free or not (#120)
      [ -d "$(workdir)" ] || own_worktree "its worktree was removed; cut again" || step_exit no-worktree "the run's worktree is gone and couldn't be recreated — the next step retries"
    else
      CRC=0; claim_checkout || CRC=$?
      case "$CRC" in
        0) ;;
        2) if [ "$(get '.launches // 0')" != 0 ] || [ -n "$(get '.session_id // empty')$(sget '.session_id // empty')" ]; then
             # It started in the checkout: its branch, receipts and transcript are there — never move it mid-run.
             step_exit checkout-held "this run started in $PROJECT's checkout — it waits for the checkout; the next step retries"
           fi
           own_worktree "another plan holds $PROJECT's checkout" || step_exit checkout-held "another plan is in $PROJECT's checkout and no worktree could be cut — the next step retries" ;;
        *) step_exit checkout-claiming "another plan is taking $PROJECT's checkout — the next step retries" ;;
      esac
    fi
    derive_stage; STAGE="$DERIVED"; record_stage
    [ "$STAGE" = unknown ] && step_exit stage-unknown "couldn't read the receipts (stage.sh) — the next step retries"
    [ "$STAGE" = done ] && { step_log done "reached its end — finishing"; finish; exit 0; }
    PROMPT="$(stage_prompt "$STAGE")"
    # Reopened: the status line's cost is the session's total and carries across — nothing to add.
    [ -n "$(get '.session_id // empty')$(sget '.session_id // empty')" ] \
      && PROMPT="The runner reopened this session after it stopped (a restart or a crash). Carry on where you were. $PROMPT"
    LRC=0; launch "$PROMPT" || LRC=$?
    [ "$LRC" = 1 ] && step_exit launch-failed "the session didn't come up (failure $(get .launch_fails))"
    [ "$LRC" = 0 ] && mark_launched "$STAGE"
    step_exit launched "the session is up at $STAGE, in $(get .permission_mode) mode"
  fi

  # 2. What the hooks say: the spend (a session id first seen in a hook is the one to reopen after a restart).
  record_spend
  # A checkpoint is done the moment its receipt is written — finish then, working or idle, the builder around
  # or not: finish types nothing into the session, so nothing has to wait.
  if is_cp; then derive_stage; record_stage; [ "$DERIVED" = done ] && { step_log done "the checkpoint's receipt is written — finishing"; finish; exit 0; }; fi

  # 3. Nothing more. A step never types into a session and never drives one (#127): the sprint moves itself
  # on at the end of each turn (its Stop hook asks `stage`) and asks the builder in its own thread at its
  # stops, so a run needs no timer. The step only records the stage and finishes a sprint that reached its PR.
  NOW_STATE="$(session_state)"
  case "$NOW_STATE" in
    working|idle) ;;
    waiting) NOW_STATE=working ;;   # written by the Notification hook before plan 3 — nothing writes it now
    *) step_exit no-report "no hook has reported yet" ;;
  esac
  if is_cp; then :
  elif [ "$NOW_STATE" = idle ]; then   # idle: the receipts as they are now, the PR's state included
    derive_stage; record_stage
    [ "$DERIVED" = done ] && { step_log done "reached its end — finishing"; finish; exit 0; }
    [ "$DERIVED" = unknown ] && step_exit stage-unknown "couldn't read the receipts (stage.sh)"
  else derive_stage cache; record_stage; fi
  at_stop "$(get .stage)" && [ "$NOW_STATE" = idle ] && step_exit at-stop "waiting on the builder's answer in the sprint's thread ($(get .stage))"
  step_exit "$NOW_STATE" "the session is $NOW_STATE at $(get .stage)"
  ;;

*) usage ;;
esac
