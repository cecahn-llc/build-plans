#!/usr/bin/env bash
# Launch a detached tmux session running `claude --remote-control` in a directory,
# wait for it to come up (answering the one-time folder-trust prompt), capture
# the session's claude.ai URL, and optionally type an opening prompt into it.
# The shared implementation behind /bp:worktree-start's `rc` mode, /remote-start,
# and any remote spawner that starts sessions on this machine.
#
#   OUT="$(rc-launch.sh DIR SESSION-NAME)" || RC=$?
#   eval "$OUT"        # RC_SESSION  RC_URL  RC_BRANCH
#
#   OUT="$(rc-launch.sh --task 'fix the thing' --permission-mode auto DIR NAME)" || RC=$?
#   eval "$OUT"        # ... plus RC_SEEDED
#
#   OUT="$(rc-launch.sh --session-id 7f3a...-b2 DIR NAME)" || RC=$?
#   eval "$OUT"        # RC_SESSION  RC_URL  RC_BRANCH — resumes instead of starting fresh
#
# Flags are optional and must come BEFORE the two positionals. With no flags at
# all the behaviour — and stdout, byte for byte — is what it has always been,
# so the callers that pass only DIR and SESSION-NAME are unaffected.
#
#   --task TEXT             type TEXT as the session's first prompt, once the
#                           session is up and the pane is positively identified
#                           as a live prompt. See "Seeding" below.
#   --permission-mode MODE  passed through to `claude`. Known modes at time of
#                           writing: acceptEdits, auto, bypassPermissions,
#                           manual, dontAsk, plan. Not validated against that
#                           list (it goes stale) — only that it is [A-Za-z]+,
#                           because the value reaches `sh -c` via tmux and, for
#                           the remote caller, originates one hop from a chat
#                           message.
#   --session-id ID         RESUME the stored session with this id instead of
#                           starting a new one, via `claude --resume ID
#                           --remote-control`. Everything after the launch —
#                           the trust prompt, the readiness wait, the URL
#                           scrape, every exit code — is the same code path,
#                           which is the entire reason this lives here rather
#                           than in the caller. Validated as [0-9a-fA-F-]+ for
#                           the same reason --permission-mode is: it reaches
#                           `sh -c` via tmux. Composes with --permission-mode.
#
#                           NOT `claude remote-control --session-id ID`, which
#                           looks the id up ON THE SERVER and is for reattaching
#                           to a live Remote Control session, not for reopening
#                           a transcript on this disk. Given a local session id
#                           it fails with "Could not reach the server to look up
#                           session <id>" — a network-shaped error for what is
#                           really the wrong id space, which is exactly the kind
#                           that costs an afternoon. Measured 2026-09-20 on
#                           Claude Code 2.1.274.
#
#   --name NAME             the session's name, passed as `--name` — the documented way to title a
#                           Remote Control session in the Claude app, and an explicit name is not
#                           overwritten by the auto-generated title. Letters, digits, spaces and
#                           · # . , : _ - only (it reaches `sh -c` via tmux, single-quoted).
#   --settings FILE         an extra settings layer (hooks, statusLine, env), passed as `--settings`.
#   --plain                 no Remote Control: the same tmux session running plain
#                           `claude` (config.sh `capabilities.remote_control`
#                           off). Ready is the live prompt rather than the RC
#                           banner, RC_URL is printed empty, and exit 4 means it
#                           never reached a prompt. The builder attaches with
#                           `tmux attach -t RC_SESSION`.
#   --system-prompt-file F  appended to the system prompt (`--append-system-prompt-file`); recorded on
#                           the session's first request and reused on resume.
#                           FILE and F must be plain paths: [A-Za-z0-9/._-] only.
#
# Exit: 0 = session up, URL captured, and (if --task) the prompt was submitted
#       2 = can't launch: bad usage, DIR missing, tmux unavailable, bad --task
#           or --permission-mode value, or tmux failed to start the session
#       3 = a tmux session by that name already exists; nothing launched.
#           RC_SESSION (the sanitized name) is still printed, so the caller can
#           attach or re-harvest the URL from the existing pane. Collision
#           POLICY belongs to the caller (worktree-start reports and won't
#           clobber; remote-start timestamps so this near-never fires).
#           This early return is also what guarantees --task can NEVER type
#           into a session somebody is already working in.
#       4 = launched, but the wait loop ended without capturing a URL. stderr
#           distinguishes a session that never reached "remote-control is
#           active" from one that's active but whose URL couldn't be scraped,
#           and includes the pane either way. A pane showing a lapsed
#           login ("run /login") ends the wait early and says so plainly. The session is LEFT RUNNING —
#           a timeout is not a failed launch, and the eval-able output is
#           still printed. If --task was given it was NOT typed.
#       5 = launched and the URL is good, but the task was not submitted.
#           Deliberately NOT folded into 4: 4 means "don't hand the user a
#           link", 5 means "the link is fine, the session is just empty", and
#           /remote-start and /bp:worktree-start both already document 4 as the
#           former. RC_SEEDED says which half failed. Session LEFT RUNNING.
#           Unreachable unless --task was passed.
#
# RC_SEEDED (printed ONLY when --task was given, so two-positional stdout is
# byte-identical rather than merely eval-compatible):
#       1 = typed and submission confirmed          → exit 0
#       2 = typed, but not confirmed submitted      → exit 5 ("open the link
#           and press Enter" — the text is sitting in the prompt). Covers both
#           "Enter was sent and no turn appeared" and "the echo never rendered
#           so Enter was never pressed". Set the instant send-keys succeeds,
#           because from then on the keystrokes ARE in the pty — reporting 0
#           here told people to paste again, which submits a doubled prompt.
#       0 = nothing typed at all                    → exit 5, or 4 with no URL
#           ("open the link and paste it" — the session is clean and empty).
#           Only reachable before send-keys: a modal was up, the pane was not a
#           live REPL, or send-keys itself failed.
#
# Two verified facts about session NAMES (don't fight either):
# - The Remote Control name Claude reports derives from the working DIRECTORY.
#   `--remote-control <name>`, `--remote-control=<name>` and
#   `--remote-control-session-name-prefix` are all ignored — don't pass them;
#   naming the directory (worktree = branch) is what makes sessions identifiable.
# - Once the session has a conversation, Claude replaces that name with an
#   auto-generated title, so ListAgents won't show the launch name. Match on its
#   tmux column instead — the tmux name ($RC_SESSION) is the durable handle.
#
# Seeding: why keystrokes, and why so cautious.
# - The task is NOT passed as `claude`'s positional prompt. That looks simpler
#   and breaks the feature: the URL is scraped from the VISIBLE pane, the TUI is
#   fullscreen with no scrollback, so a session that starts working immediately
#   scrolls the banner away before it can be read. Typing after the scrape is
#   safe by construction. (`--remote-control [name]` also takes an optional
#   value, so a task passed there silently becomes the session name.)
# - In a dialog, Claude Code binds y -> confirm-yes, n -> confirm-no and space
#   -> toggle, ON THE CHARACTER, with no Enter. So typing free text at a modal
#   ANSWERS it: a task starting "no, don't..." declines a trust prompt and kills
#   the session. Hence: type only when the pane is positively a live prompt with
#   no known modal over it, verify the text echoed before pressing Enter, and
#   never press a speculative second Enter. If the pane can't be identified,
#   hand the session over empty and say so — same stance as the trust prompt
#   below ("a visible stuck prompt beats a session silently declined shut").
#
# Worst case runtime is ~46s (40s wait loop + ~6s of seed verification). The
# verification polls are load-bearing, not padding.
set -euo pipefail

# ── UI strings scraped from the Claude Code TUI ───────────────────────────────
# Verified against Claude Code 2.1.258-259, tmux 3.6a, on 2026-09-02. These are the
# ONLY coupling to Claude Code's rendering: when an update breaks this script,
# re-check them here first rather than hunting through the logic.
MARK_ACTIVE="remote-control is active"   # the RC banner, carries the URL
MARK_BUSY="esc to interrupt"             # a turn is running == the prompt submitted
MARK_TRUST="trust this folder"           # the folder-trust dialog
MARK_PASTE="Pastedtext#"                 # squashed "[Pasted text #1 +N lines]"
# The claude.ai login has lapsed (grep -iE). Seen 2026-11-18: "Login expired ·
# Please run /login", "/remote-control requires a claude.ai subscription. Run
# /login", "OAuth token unavailable — run /login".
MARK_LOGIN_RE='run /login|login expired|not logged in|oauth token unavailable'

# Startup modals that can sit OVER a live REPL. Never type while one is up.
is_modal() {
  case "$1" in
    *"$MARK_TRUST"*|*"trust these settings"*|*"Bypass Permissions mode"* \
    |*"Yes, I accept"*|*"No, exit"*|*"Take the tour"*|*"Press Enter to"*) return 0 ;;
  esac
  return 1
}

# ── Arguments ────────────────────────────────────────────────────────────────
TASK=""; TASK_SET=""; PERM=""; SESSION_ID=""; RCNAME=""; XSETTINGS=""; SPFILE=""; PLAIN=""
while [ $# -gt 0 ]; do
  case "$1" in
    --task)              [ $# -ge 2 ] || { echo "rc-launch: --task needs a value" >&2; exit 2; }
                         TASK="$2"; TASK_SET=1; shift 2 ;;
    --task=*)            TASK="${1#--task=}"; TASK_SET=1; shift ;;
    --permission-mode)   [ $# -ge 2 ] || { echo "rc-launch: --permission-mode needs a value" >&2; exit 2; }
                         PERM="$2"; shift 2 ;;
    --permission-mode=*) PERM="${1#--permission-mode=}"; shift ;;
    --session-id)        [ $# -ge 2 ] || { echo "rc-launch: --session-id needs a value" >&2; exit 2; }
                         SESSION_ID="$2"; shift 2 ;;
    --session-id=*)      SESSION_ID="${1#--session-id=}"; shift ;;
    --name)              [ $# -ge 2 ] || { echo "rc-launch: --name needs a value" >&2; exit 2; }
                         RCNAME="$2"; shift 2 ;;
    --settings)          [ $# -ge 2 ] || { echo "rc-launch: --settings needs a value" >&2; exit 2; }
                         XSETTINGS="$2"; shift 2 ;;
    --system-prompt-file) [ $# -ge 2 ] || { echo "rc-launch: --system-prompt-file needs a value" >&2; exit 2; }
                         SPFILE="$2"; shift 2 ;;
    --plain)             PLAIN=1; shift ;;
    --)                  shift; break ;;
    -*)                  echo "rc-launch: unknown option: $1" >&2; exit 2 ;;
    *)                   break ;;
  esac
done

DIR="${1:-}"; NAME="${2:-}"
[ -n "$DIR" ] && [ -n "$NAME" ] || {
  echo "usage: rc-launch.sh [--task TEXT] [--permission-mode MODE] [--session-id ID] [--name NAME] [--settings FILE] [--system-prompt-file F] [--plain] DIR SESSION-NAME" >&2; exit 2; }
[ $# -le 2 ] || {
  echo "rc-launch: unexpected argument: $3 — flags must come before DIR and SESSION-NAME (did an unquoted \$TASK split?)" >&2
  exit 2; }
[ -d "$DIR" ] || { echo "rc-launch: no such directory: $DIR" >&2; exit 2; }
case "$RCNAME" in *[!A-Za-z0-9\ ·#.,:_-]*) echo "rc-launch: --name may only hold letters, digits, spaces and · # . , : _ -" >&2; exit 2 ;; esac
for f in "$XSETTINGS" "$SPFILE"; do
  [ -z "$f" ] && continue
  case "$f" in *[!A-Za-z0-9/._-]*) echo "rc-launch: path must be [A-Za-z0-9/._-] only: $f" >&2; exit 2 ;; esac
  [ -f "$f" ] || { echo "rc-launch: no such file: $f" >&2; exit 2; }
done
command -v tmux >/dev/null 2>&1 || { echo "rc-launch: tmux is not installed (or not on PATH)" >&2; exit 2; }

# Alphabetic-only, rather than a hardcoded mode list that goes stale. Injection-
# proof either way; a typo'd-but-alphabetic mode is rejected by `claude` itself,
# the pane dies, and you get exit 4 with the error in stderr.
case "$PERM" in
  "") ;;
  *[!A-Za-z]*) echo "rc-launch: invalid --permission-mode: $PERM" >&2; exit 2 ;;
esac

# Same reasoning as above: the value reaches `sh -c` through tmux. Hex and dashes
# is what a session id is; anything else is either a typo or an attempt.
case "$SESSION_ID" in
  "") ;;
  *[!0-9a-fA-F-]*) echo "rc-launch: invalid --session-id: $SESSION_ID" >&2; exit 2 ;;
esac

if [ -n "$TASK_SET" ]; then
  TASK="${TASK#"${TASK%%[![:space:]]*}"}"          # ltrim
  TASK="${TASK%"${TASK##*[![:space:]]}"}"          # rtrim
  [ -n "$TASK" ] || { echo "rc-launch: --task is empty" >&2; exit 2; }
  # Flatten. A bare CR is submit, and newline-as-newline depends on a keybinding
  # the user can rebind — half a prompt submitted is the worst available failure.
  TASK="$(printf '%s' "$TASK" | tr '\r\n\t' '   ' | tr -s ' ')"
  # Cap rather than truncate: silently shortening someone's prompt is not an option.
  [ "${#TASK}" -le 2000 ] || { echo "rc-launch: --task is ${#TASK} chars; cap is 2000" >&2; exit 2; }
  # A tmux argv element ending in ';' is a command separator, eaten at the parse
  # layer where neither -l nor -- helps. One trailing space is semantically free.
  case "$TASK" in *\;) TASK="$TASK " ;; esac
fi

SESSION="$(printf '%s' "$NAME" | tr './:' '---')"   # tmux-forbidden characters

# "=" forces an exact-name match — bare -t also matches by prefix, which would
# make session "foo" collide with an existing "foo-2".
if tmux has-session -t "=$SESSION" 2>/dev/null; then
  printf 'RC_SESSION=%q\n' "$SESSION"
  echo "rc-launch: tmux session '$SESSION' already exists — not clobbering it" >&2
  exit 3
fi

# Byte-identical to the historical launch string when no flag is given.
#
# Resume is `--resume ID` added to the SAME top-level `--remote-control` form
# the other branches use, so one code path covers all three. Verified end to end
# 2026-09-20 on Claude Code 2.1.274: the pane comes up carrying the prior
# conversation and banners "/remote-control is active · … https://claude.ai/code
# /session_…", which MARK_ACTIVE matches as a substring and the URL scrape reads
# unchanged. The leading slash on that banner is why MARK_ACTIVE must stay a
# substring test rather than a line anchor.
#
# A resumed session restores the CONVERSATION, not the working tree — it opens
# on whatever branch DIR is on now, which may not be the branch it ran on.
PREFIX='claude'
[ -z "$PERM" ] || PREFIX="claude --permission-mode $PERM"
[ -z "$XSETTINGS" ] || PREFIX="$PREFIX --settings $XSETTINGS"
[ -z "$SPFILE" ]    || PREFIX="$PREFIX --append-system-prompt-file $SPFILE"
[ -z "$RCNAME" ]    || PREFIX="$PREFIX --name '$RCNAME'"
if [ -n "$SESSION_ID" ]; then
  LAUNCH="$PREFIX --resume $SESSION_ID --remote-control"
elif [ -n "$PERM" ] || [ -n "$XSETTINGS$SPFILE$RCNAME" ]; then
  LAUNCH="$PREFIX --remote-control"
else
  LAUNCH='claude --remote-control'
fi
[ -z "$PLAIN" ] || LAUNCH="${LAUNCH% --remote-control}"   # every form above ends in it
tmux new-session -d -s "$SESSION" -c "$DIR" "$LAUNCH" \
  || { echo "rc-launch: tmux failed to start session '$SESSION'" >&2; exit 2; }

# Answer the folder-trust prompt. A directory Claude Code has never seen opens on
# "Quick safety check: is this a project you created or one you trust?" and goes no
# further until someone answers. It's a checkout of the user's own repo, so accept.
#
# The dialog opens with "No, exit" SELECTED — a bare Enter declines and the session
# dies (verified 2026-08-28 on v2.1.251, in a fresh worktree under ~/code; the path
# being inside the user's own tree makes no difference). It also hides its option
# indexes, so there is no "1" to press either. So walk the ❯ marker onto the Yes row
# and only then confirm. Reading the marker instead of assuming a fixed number of
# Downs also keeps this correct if the row order ever flips.
#
# Never presses Enter on an unconfirmed position: if the marker can't be found on
# the Yes row, leave the prompt untouched and let the wait loop time out with the
# pane in stderr. A visible stuck prompt beats a session silently declined shut.
trust_prompt() {
  local i pane
  for i in 1 2 3 4; do
    pane="$(tmux capture-pane -p -t "$SESSION" 2>/dev/null || true)"
    case "$pane" in
      *"$MARK_TRUST"*) ;;
      *) return 1 ;;   # prompt gone (answered, or the session died) — nothing to do
    esac
    if printf '%s\n' "$pane" | grep -q '❯.*Yes, I trust this folder'; then
      tmux send-keys -t "$SESSION" Enter
      return 0
    fi
    tmux send-keys -t "$SESSION" Down
    perl -e 'select(undef,undef,undef,0.4)'
  done
  return 1
}

# Wait for it to come up, clearing the trust prompt on the way. Typically ready in
# ~3 loops. TRUST_TRIES bounds the retries so a pane caught mid-render gets another
# go, without hammering Down at a dialog this can't read.
# NB: bare -t here, not "=$SESSION" — capture-pane/send-keys take a PANE target,
# and the "=" exact-match form fails there ("can't find pane") on tmux 3.6a.
RC_URL=""; TRUSTED=""; TRUST_TRIES=0; ACTIVE=""; PROMPTED=""; DIED=""; LOGGED_OUT=""
for _ in $(seq 1 40); do
  # A session that died (bad --permission-mode, claude not on the tmux server's
  # PATH) would otherwise burn the full 40s and then report a misleading timeout.
  if ! tmux has-session -t "=$SESSION" 2>/dev/null; then DIED=1; break; fi
  PANE="$(tmux capture-pane -p -t "$SESSION" 2>/dev/null || true)"
  # --plain has no banner: ready is the REPL's input box — a ❯ line directly under a ──── rule — with no
  # startup dialog over it. A menu (the login picker) also draws ❯, but beside an option, not under the
  # box's top rule; the empty box shows placeholder text after ❯, so don't require a bare ❯. A lapsed
  # login is checked first. Verified 2026-12-11 on Claude Code 2.1.346.
  if [ -n "$PLAIN" ]; then
    if grep -qiE "$MARK_LOGIN_RE" <<<"$(tail -n 12 <<<"$PANE")"; then LOGGED_OUT=1; break; fi
    if ! is_modal "$PANE" && printf '%s\n' "$PANE" | awk '/^─/{r=NR} /^❯/{ if (r && NR==r+1) f=1 } END{exit !f}'; then ACTIVE=1; break; fi
  fi
  case "$PANE" in
    *"$MARK_ACTIVE"*)
      ACTIVE=1
      RC_URL="$(printf '%s\n' "$PANE" | grep -o 'https://claude.ai/code/session_[A-Za-z0-9]*' | head -1 || true)"
      break ;;
    *"$MARK_TRUST"*)
      PROMPTED=1
      if [ -z "$TRUSTED" ] && [ "$TRUST_TRIES" -lt 3 ]; then
        TRUST_TRIES=$((TRUST_TRIES + 1))
        trust_prompt && TRUSTED=1
      fi ;;
  esac
  # A lapsed claude.ai login never reaches the RC banner; without this it burns
  # the full 40s and reports a generic timeout ("never became ready"). Bottom of
  # the pane only: a --resume redraws an old transcript that may quote the phrase.
  if grep -qiE "$MARK_LOGIN_RE" <<<"$(tail -n 12 <<<"$PANE")"; then LOGGED_OUT=1; break; fi
  perl -e 'select(undef,undef,undef,1)'   # 1s — callers run under the Bash tool, which blocks a foreground `sleep`
done

BRANCH="$(git -C "$DIR" branch --show-current 2>/dev/null || true)"
[ -n "$BRANCH" ] || BRANCH="$(git -C "$DIR" rev-parse --short HEAD 2>/dev/null || true)"  # detached HEAD → short SHA; non-git → empty

# ── Seeding ──────────────────────────────────────────────────────────────────
# Must be called in a condition (`seed_task || true`), never bare: a function
# whose last command is a failed test returns non-zero, which under `set -e`
# would abort AFTER the session is live and BEFORE the RC_* block is printed —
# indistinguishable, to the caller, from a launch that produced nothing.
seed_task() {
  local pane squashed frag lastprompt echoed i
  frag="$(printf '%s' "${TASK:0:24}" | tr -d '[:space:]│|╭╮╰╯─')"

  perl -e 'select(undef,undef,undef,1.2)'          # let the REPL finish its first paint
  pane="$(tmux capture-pane -p -t "$SESSION" 2>/dev/null || true)"

  if is_modal "$pane"; then SEED_WHY="a startup dialog is on screen"; return 1; fi
  if [ -z "$PLAIN" ]; then
    case "$pane" in
      *"$MARK_ACTIVE"*) ;;
      *) SEED_WHY="the pane no longer looks like a live REPL"; return 1 ;;
    esac
  fi

  # -l: literal, or a one-word task that is a key name fires as that key (Up
  #     recalls history, Enter submits empty, C-c interrupts).
  # --: or a task starting with '-' is parsed as a tmux flag.
  tmux send-keys -t "$SESSION" -l -- "$TASK" 2>/dev/null \
    || { SEED_WHY="send-keys failed"; return 1; }
  # The keystrokes are in the pty from here on, whether or not we manage to
  # confirm the echo. SEEDED must say so immediately: leaving it 0 until the
  # confirmation loop meant a slow repaint reported "nothing was typed — open it
  # and paste the task", and pasting again submits a doubled prompt.
  SEEDED=2

  # Confirm the echo BEFORE pressing Enter. Squash whitespace and box-drawing
  # characters from both sides so a wrapped or boxed pane still matches.
  # ECHOED is separate from SEEDED on purpose. SEEDED=2 already means "the text
  # is in the pty"; this gates only whether we are willing to press Enter, and
  # that gate must stay closed on an unconfirmed pane.
  echoed=""
  for i in 1 2 3 4 5 6; do
    perl -e 'select(undef,undef,undef,0.4)'
    pane="$(tmux capture-pane -p -t "$SESSION" 2>/dev/null || true)"
    squashed="$(printf '%s' "$pane" | tr -d '[:space:]│|╭╮╰╯─')"
    case "$squashed" in
      *"$frag"*|*"$MARK_PASTE"*) echoed=1; break ;;
    esac
  done
  [ -n "$echoed" ] || { SEED_WHY="the task was typed but never appeared in the prompt, so Enter was not pressed"; return 1; }

  tmux send-keys -t "$SESSION" Enter
  # Confirm the submit. A bare /command with no arguments needs two Enters (the
  # command popup eats the first) — callers should always pass arguments. We do
  # NOT fire a speculative second Enter: unverified Enter presses are the exact
  # bug the trust-prompt comment above spends ten lines warning about.
  #
  # TWO complementary signals, because "a turn is running" alone gives false
  # negatives: a fast turn can start and finish inside this window (verified
  # 2026-09-02 — a 1s turn completed and was still reported unsubmitted). The
  # second signal is that the task text has LEFT the input line: on submit it
  # echoes into the transcript above and the prompt at the bottom goes empty.
  # Checking the last prompt line specifically is what distinguishes those.
  for i in 1 2 3 4 5 6; do
    perl -e 'select(undef,undef,undef,0.4)'
    pane="$(tmux capture-pane -p -t "$SESSION" 2>/dev/null || true)"
    case "$pane" in *"$MARK_BUSY"*) SEEDED=1; return 0 ;; esac
    # awk, not grep: always exits 0, so no pipefail hazard on a non-match.
    lastprompt="$(printf '%s\n' "$pane" | awk '/❯/{l=$0} END{print l}')"
    if [ -n "$lastprompt" ]; then
      squashed="$(printf '%s' "$lastprompt" | tr -d '[:space:]│|╭╮╰╯─')"
      case "$squashed" in
        *"$frag"*) ;;                    # still sitting unsent in the prompt
        *) SEEDED=1; return 0 ;;         # left the input line == submitted
      esac
    fi
  done
  SEED_WHY="Enter was sent but no running turn appeared — the text may still be in the prompt"
  return 1                                          # SEEDED stays 2
}

SEEDED=0; SEED_WHY=""
if [ -n "$TASK_SET" ]; then
  if [ -n "$ACTIVE" ]; then
    seed_task || true
  else
    SEED_WHY="the session never reached '$MARK_ACTIVE'"
  fi
fi

# %q, not hand-wrapped quotes: a quote in a branch name must not break (or
# inject into) the caller's eval — same output contract as target.sh.
printf 'RC_SESSION=%q\nRC_URL=%q\nRC_BRANCH=%q\n' "$SESSION" "$RC_URL" "$BRANCH"
[ -z "$TASK_SET" ] || printf 'RC_SEEDED=%q\n' "$SEEDED"

# --plain has no URL to capture: there, only never reaching a prompt is a failure.
if [ -z "$ACTIVE" ] || { [ -z "$PLAIN" ] && [ -z "$RC_URL" ]; }; then
  { if [ -n "$DIED" ]; then
      echo "rc-launch: '$SESSION' exited before becoming ready — check that 'claude' is on the tmux server's PATH and that any --permission-mode value is valid"
    elif [ -n "$LOGGED_OUT" ]; then
      echo "rc-launch: Claude is logged out on this machine — run /login (or 'claude auth login') in any session here, then start again. '$SESSION' was left running; kill it with: tmux kill-session -t '$SESSION'"
    elif [ -n "$ACTIVE" ]; then
      echo "rc-launch: '$SESSION' reached '$MARK_ACTIVE' but no session URL could be scraped — pane:"
    elif [ -n "$PROMPTED" ] && [ -z "$TRUSTED" ]; then
      echo "rc-launch: '$SESSION' is stuck on the folder-trust prompt — the 'Yes, I trust this folder' row could not be located, so nothing was confirmed. Attach and answer it by hand: tmux attach -t '$SESSION'"
    else
      echo "rc-launch: timed out waiting for '$MARK_ACTIVE' in '$SESSION' — current pane:"
    fi
    [ -z "$TASK_SET" ] || echo "rc-launch: the task was NOT seeded ($SEED_WHY) — the session is empty."
    tmux capture-pane -p -t "$SESSION" 2>/dev/null || echo "(pane unreadable)"
  } >&2
  exit 4
fi

if [ -n "$TASK_SET" ] && [ "$SEEDED" != 1 ]; then
  { echo "rc-launch: '$SESSION' is up and its URL was captured, but the task was not submitted ($SEED_WHY)."
    if [ "$SEEDED" = 2 ]; then
      echo "rc-launch: the text is typed into the prompt — open the session and press Enter."
    else
      echo "rc-launch: nothing was typed — the session is clean and empty; open it and paste the task."
    fi
    tmux capture-pane -p -t "$SESSION" 2>/dev/null || echo "(pane unreadable)"
  } >&2
  exit 5
fi

exit 0
