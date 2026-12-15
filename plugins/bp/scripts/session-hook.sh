#!/usr/bin/env bash
# The live sprint session's hooks and status line, in one script: they tell the plan runner what the
# session is doing, carry its spend, and move the sprint on from stage to stage. Wired by the per-sprint
# settings file plan-execute.sh writes (processes/unattended-runs.md §2).
#
#   session-hook.sh <status-file> <event>      # the hook's JSON on stdin
#
# <event>: prompt (UserPromptSubmit) · stop (Stop) · answered (PostToolUse on AskUserQuestion) ·
#          posttool (PostToolUse on Agent/Task/Skill — an agent or a forked skill launched in the background) ·
#          statusline (the status line command)
#
# The status file (<stem>.session.json) is the hooks' alone: {session_id, state, state_at, last_human_at,
# cost, asks, bg, …}; state is working | idle. bg is the background work the session started and hasn't heard
# back from ({id: {at, ids}}): a turn that ends while any is running is waiting, not stuck. asks counts the
# questions the builder answered in the thread (the PR's run numbers). What the hooks *read* — the session's
# name and link, where the runner copy is — is the runner's control file beside it (<stem>.control.json),
# which the hooks never write, so neither side can overwrite the other's values. A prompt the runner typed is
# told from the builder's by a fresh `<status-file>.runner` token the runner writes just before it types.
#
# Nothing here reaches the plan's main thread: the sprint's stops are asks in its own thread (plan 3).
# Never fails the session: any error is swallowed and the hook exits 0.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
SF="${1:-}" EV="${2:-}"
IN="$(cat)"
[ -n "$SF" ] && [ -f "$SF" ] || { [ "$EV" = statusline ] && echo ""; exit 0; }

python3 -I - "$SF" "$EV" "$IN" "$DIR" <<'PY'
import fcntl, json, os, sys, time, subprocess, tempfile
sf, ev, raw, here = sys.argv[1:5]
try:
    inp = json.loads(raw or "{}")
except Exception:
    inp = {}
# Several hooks run at once (the status line saves on every render), so every read-modify-write of the
# status file happens under one lock — otherwise a status-line save can undo a Stop.
lockf = open(sf + ".lock", "a")
fcntl.flock(lockf, fcntl.LOCK_EX)
try:
    st = json.load(open(sf))
except Exception:
    st = {}
ctlp = sf[:-len(".session.json")] + ".control.json" if sf.endswith(".session.json") else sf + ".control"
try:
    ctl = json.load(open(ctlp))
except Exception:
    ctl = {}
now = int(time.time())

def save():
    d = os.path.dirname(sf)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".status.")
    with os.fdopen(fd, "w") as f:
        json.dump(st, f)
    os.replace(tmp, sf)

def runner_typed():
    tok = sf + ".runner"
    try:
        fresh = now - int(os.path.getmtime(tok)) <= 600   # a launch can sit at dialogs for minutes before its prompt lands
        os.remove(tok)
        return fresh
    except FileNotFoundError:
        return False

if inp.get("session_id"):
    st["session_id"] = inp["session_id"]

def runner(*args, timeout=200):   # `finish` writes the PR body — GitHub calls and the lane lock; the Stop hook allows 240
    """Run this session's copy of the plan runner (ctl.runner) — None when it can't be asked."""
    exe = ctl.get("runner")
    if not exe or not os.path.exists(exe):
        return None
    env = dict(os.environ, CC_PLAN_STATE_DIR=ctl.get("state_dir") or "", CC_RUNNER_HOME=ctl.get("cc_home") or "")
    try:
        r = subprocess.run([exe, ctl["project"], str(ctl["plan_id"]), *args, "--sprint", str(ctl["sprint"])],
                           capture_output=True, text=True, timeout=timeout, env=env)
        if r.returncode != 0:   # kept for diagnosis — the hook itself never fails the session
            with open(sf + ".hook.err", "a") as f:
                f.write(f"{time.strftime('%F %T')} {args[0]} exit {r.returncode}: {r.stderr.strip()[-500:]}\n")
        return r if r.returncode == 0 else None
    except Exception:
        return None

BG_TTL = 2 * 3600   # a background entry no completion ever cleared stops counting after this

def bg_live():
    """The background work still running, with expired entries dropped."""
    bg = {k: v for k, v in (st.get("bg") or {}).items() if now - int((v or {}).get("at", 0)) < BG_TTL}
    st["bg"] = bg
    return bg

def bg_done(text):
    """A <task-notification> names its tool use and its task id; whichever matches clears the entry."""
    import re
    ids = set(re.findall(r"<(?:tool-use-id|task-id)>\s*([^<\s]+)\s*</", text))
    if ids:
        st["bg"] = {k: v for k, v in (st.get("bg") or {}).items() if k not in ids and not (set((v or {}).get("ids") or []) & ids)}

MAX_CHAIN = 60   # a hard bound on stages chained with no prompt between them — the loop's last guard

if ev == "prompt":
    p = inp.get("prompt") or ""
    if runner_typed():
        by = "runner"
    elif p.lstrip().startswith("<cross-session-message"):
        by = "message"   # another session — not the builder at this keyboard
    elif p.lstrip().startswith("<task-notification") or "<task-notification>" in p:
        by = "task"
        bg_done(p)
    else:
        # The builder typed. "carry on" (or continue, go on, keep going, resume, go ahead) hands the sprint back
        # to the hook — after a halt, an unconfirmed launch, or a turn of their own; anything else is their turn.
        import re
        # The bare phrase only: "go ahead and fix X, then stop" is an instruction, and their turn.
        by = "handback" if re.fullmatch(r"\s*(carry on|continue|go on|keep going|resume|go ahead)\s*[.!]*\s*(please)?\s*[.!]*\s*", p, re.I) else "human"
        st["last_human_at"] = now
    st.update(state="working", state_at=now, turn_by=by, chain=0)
    if by != "task":   # a launch, a message or the builder: the stuck count and the stop's ask start again from here
        st.update(last_sig=None, same_sig=0, noted=None, asked=None)
    save()
elif ev == "answered":
    # The builder answered a question in the thread. Not a prompt: the turn carries on, and stays the hook's.
    st["last_human_at"] = now
    st.update(state="working", state_at=now, asks=(st.get("asks") or 0) + 1)
    save()
elif ev == "stop":
    # The sprint moves itself on (#127): at the end of every turn, ask the runner what the receipts say and
    # either keep going with the next stage's instruction, or let the turn end — at a stop the builder has been
    # asked about, when the builder is driving, when the stage can't be read, or after three turns without
    # progress. Every end that needs the builder says so in the thread, once; nothing goes anywhere else.
    MINE = ("noted", "asked", "held_at", "held_sig", "last_sig", "same_sig", "chain", "turn_by")
    def idle(why):
        st.update(state="idle", state_at=now, stop_why=why)
        save()
    def call(*args):
        """The runner, with the status file RELEASED — the status line and the other hooks keep saving while
        it works — then re-locked and re-read, with only this hook's own fields laid back over it."""
        global lockf, st
        save()
        lockf.close()
        r = runner(*args)
        lockf = open(sf + ".lock", "a")
        fcntl.flock(lockf, fcntl.LOCK_EX)
        try:
            fresh = json.load(open(sf))
        except Exception:
            fresh = {}
        st = {**fresh, **{k: st[k] for k in MINE if k in st}}
        return r
    def note(key, why, msg):
        """Say why in the thread, once per key, then let the turn end. The session says it — a hook's own message
        may not reach the Claude app — so the first time blocks with the line to say, and the turn end after it
        (same key) is the stop."""
        if st.get("noted") == key:
            idle(why)
            return
        st["noted"] = key
        st.update(state="working", state_at=now, stop_why=why)
        save()
        print(json.dumps({"decision": "block", "reason":
            f"Say this to the builder in one line, as it is, then end your turn — do nothing else: {msg}"}))
    def carry(prompt):
        st.update(state="working", state_at=now, chain=(st.get("chain") or 0) + 1)
        save()
        print(json.dumps({"decision": "block", "reason": prompt or "Carry on with the sprint."}))
    if not ctl.get("runner"):
        idle("no runner")
    else:
        r = call("stage", "--cache")
        try:
            s = json.loads(r.stdout) if r else {}
        except Exception:
            s = {}
        stage, sig = s.get("stage") or "unknown", s.get("sig") or ""
        held = st.get("held_at")
        # The builder's turn is theirs — the hook lets it end. Unless it lifted the stop the sprint was waiting at
        # (they typed "approved" instead of clicking, and the receipt is written): then the sprint carries on. A
        # "carry on" from them is a hand-back (`handback`), never their turn.
        # A builder's turn that changed what they were asked about (typed changes, the plan rewritten) is put to
        # them again, as a "Change something" click would be: the stop's signature moved.
        lifted = held and stage not in ("unknown", "unsupervised") and (stage != held or sig != st.get("held_sig"))
        builders = st.get("turn_by") == "human" and not lifted
        if stage == "unsupervised":
            idle("not supervised")                 # stopped, or a finished sprint's set-aside session: stand down
        elif stage == "done":                      # first, whoever began the turn: a PR reached in the builder's turn still finishes the run
            st["held_at"] = None
            r = call("finish")
            if r is None:                          # never silent: nothing else retries it
                note(f"finish:{sig}", "couldn't finish the run",
                     f"The sprint reached its PR but couldn't finish its run (the error is in {sf}.hook.err). Say \"carry on\" to try again, or run /bp:build-plan in the plan's main thread.")
            else:
                line = (r.stdout.strip().splitlines() or [""])[-1]
                if line:
                    note("done", "done", line)
                else:
                    idle("done")                   # finished already: said once
        elif builders:
            idle("the builder's turn")
        elif stage == "unknown":
            note(f"unknown:{sig}", "the stage can't be read",
                 "The sprint can't read its stage from its receipts (stage.sh), so it has stopped. Have a look, or say \"carry on\".")
        elif (st.get("chain") or 0) >= MAX_CHAIN:
            note(f"chain:{stage}:{sig}", f"{MAX_CHAIN} stages chained",
                 f"The sprint chained {MAX_CHAIN} stages without a prompt between them, so it has stopped at {stage}. Say \"carry on\" to let it go on.")
        elif s.get("at_stop"):
            # approve or test: the builder is asked here, once per stage and signature. Asked already (they said
            # "not yet", or the turn ended without an answer) → the turn ends and the sprint waits. A new signature
            # (a re-plan, a fix commit) asks again — a "still good?" after /bp:review's own ask can repeat it once.
            st["held_at"] = stage
            st["held_sig"] = sig
            key = f"{stage}:{sig}"
            if st.get("asked") == key:
                st["asked"] = key
                idle(f"waiting on the builder at {stage}")
            else:
                st["asked"] = key
                st.update(turn_by="hook")
                carry(s.get("prompt"))
        elif bg_live():
            # Waiting on its own background agents isn't "no progress": the turn ends quietly — no stuck count,
            # no chain, no next-stage prompt — and the agent's completion notice wakes the session.
            idle(f"waiting on background work ({len(st['bg'])})")
        else:
            st["held_at"] = None
            same = (st.get("same_sig") or 0) + 1 if st.get("last_sig") == f"{stage}:{sig}" else 1
            st.update(last_sig=f"{stage}:{sig}", same_sig=same)
            if same >= 3:
                note(f"stuck:{stage}:{sig}", f"no progress at {stage}",
                     f"No progress at {stage} in three turns, so the sprint has stopped. Over to you — say what to do, or \"carry on\".")
            else:
                if st.get("turn_by") in ("human", "handback"):
                    st["turn_by"] = "hook"   # the builder lifted a stop, or handed it back: from here the hook drives again
                carry(s.get("prompt"))
elif ev == "posttool":
    # Background work started: an agent launched async. Keyed by the tool use, with any agent id its result
    # names, so the completion notice can clear it whichever it carries. Only agents: a background Bash (a dev
    # server) may never finish, and a foreground call's output can mention "background" in passing.
    import re
    ti = inp.get("tool_input") or {}
    resp = inp.get("tool_response") or ""
    out = json.dumps(resp)
    # Claude Code hands the hook a structured result — {"isAsync": true, "status": "async_launched", "agentId": …} —
    # and agents run in the background by default, so run_in_background is usually absent (#155). The text
    # forms stay for older harnesses that pass the rendered result.
    # A forked Skill (/code-review's fork) can run in the background too, ending with the same <task-notification>
    # (#155) — its result reads "launched (forked execution, running in the background)". Only the background part
    # counts: a fork that finished in the call would mute the stuck rule for the whole TTL.
    structured = isinstance(resp, dict) and (resp.get("isAsync") is True or resp.get("status") == "async_launched")
    if inp.get("tool_name") in ("Agent", "Task", "Skill") and (structured or ti.get("run_in_background") or re.search(r"async[ _]agent[ _]launched|async_launched|running in (the )?background", out, re.I)):
        ids = [str(resp[k]) for k in ("agentId", "taskId", "task_id") if isinstance(resp, dict) and resp.get(k)]
        ids += [i for i in re.findall(r"(?:agentId|task[_ ]id|with ID)[\"']?\s*[:=]?\s*[\"']?([A-Za-z0-9_-]{6,})", out) if i not in ids]
        key = inp.get("tool_use_id") or (ids[0] if ids else f"bg-{now}")
        bg = st.get("bg") or {}
        bg[key] = {"at": now, "ids": ids}
        st.update(bg=bg)
        save()
elif ev == "statusline":
    c = (inp.get("cost") or {}).get("total_cost_usd")
    if isinstance(c, (int, float)) and round(float(c), 4) != st.get("cost"):
        st["cost"] = round(float(c), 4)   # only the cost — and only when it changed
        save()
    name = ctl.get("name") or inp.get("session_name") or ""
    spent = (st.get("cost", 0) or 0) + (ctl.get("spent_before", 0) or 0)   # earlier sessions of the sprint count too
    print(f"{name} · ${spent:.2f}")
PY
exit 0
