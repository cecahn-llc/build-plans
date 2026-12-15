# The Browser Pass

This procedure is the **browser leg** of the Review stage in `processes/issue-pipeline.md`. It
launches the app, drives a real browser through each acceptance criterion on the issue, captures one
labelled screenshot per criterion, and — when this machine has screenshots set to `r2` — **uploads
those screenshots to Cloudflare R2** so they're shareable the moment they exist. Screenshots are a
choice (`capabilities.screenshots` in `cc.config.json`: `r2` · `local` · `none`; absent = `local`).
 It **persists a durable artifact**
(`tmp/browser-tests/<branch>.md` + the screenshots + their public URLs) whose `tested_sha` lets `/bp:pr`
tell whether the evidence still covers the current diff.

> **`/bp:review` runs this for you, in parallel with the diff review.** That's the normal path —
> build → **`/bp:review`** → `/bp:pr`. `/bp:review` drives this procedure in a subagent while the built-in
> `/code-review` reads the diff, then compiles both into one verdict. Follow it on its own when you
> want the UI re-driven *without* re-reviewing the diff (after a CSS tweak, say), or when a browser
> pass is all you're after.
>
> **When run as `/bp:review`'s leg** you'll be handed `CLAUDE_PLUGIN_ROOT`, `WORKDIR`, `TARGET_*`, `BRANCH`,
> `ISSUE`, `SHA`, `BT_BASE_URL`, and `BT_AUTH`, with the app **already running**. Skip Steps 0, 1,
> and 3; execute Steps 2, 4, 4.5, and 5. Set `SCRIPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/scripts"`
> yourself — Step 0 would have done it and you're skipping it. Don't start or stop a dev server, and don't write the
> user-facing sign-off; the orchestrator reports.

**Web UI only, and honest about it.** It covers exactly what a browser can reach; anything it can't
reach unattended (a login wall, an external service) is reported **not covered** with the reason —
**never silently skipped, never reported as passing.** CLIs, native apps, and background jobs are out
of scope by design.

**Claude drives the browser** via the Playwright MCP — not a human clicking while Claude watches. The
Playwright browser runs on the dev box, so it reaches the dev server on `localhost:<port>` (a
`DEV_BASE_URL` for showing *you* a page is a different matter; Playwright is server-side).

**One browser per session — never a shared one.** Two browser legs at once (two lanes of a build
plan, each its own session) must not drive each other's pages: one lane's `navigate` can land between another lane's navigate
and keystroke, and its typing goes to the wrong app.
Every session the plan runner launches sets `PLAYWRIGHT_MCP_ISOLATED=true` in its environment, so its
Playwright MCP starts an in-memory, per-session browser profile instead of the shared persistent one.
In a session you started yourself, while another browser leg may be running: start Claude with
`PLAYWRIGHT_MCP_ISOLATED=true claude …` (the plugin's launch command takes no flags, but
`@playwright/mcp` reads the variable), or, if the MCP was configured some way that ignores it, drive a
standalone browser instead — `npx playwright open <url>` / a scripted Chromium — and say so in the
report. The cost of isolation is that nothing persists between runs: no saved login, which this procedure
never relies on anyway.

**A lane tests its own port.** When `CC_DEV_PORT` is set (the plan runner sets it per lane), start the
dev server on that port — `--port "$CC_DEV_PORT"`, which overrides a port pinned in the app's config
(Vite's `server.port` with `strictPort` included) — and test `http://localhost:$CC_DEV_PORT`. Never take
a port another lane may hold.

> **Load the browser tools first.** The Playwright MCP tools are deferred. Before you drive anything
> (Step 4 — and note the leg path skips Step 3, so don't anchor this on reaching it), load them in
> one call: `ToolSearch "select:mcp__plugin_playwright_playwright__browser_navigate,mcp__plugin_playwright_playwright__browser_snapshot,mcp__plugin_playwright_playwright__browser_click,mcp__plugin_playwright_playwright__browser_type,mcp__plugin_playwright_playwright__browser_wait_for,mcp__plugin_playwright_playwright__browser_take_screenshot,mcp__plugin_playwright_playwright__browser_navigate_back,mcp__plugin_playwright_playwright__browser_close"`.

## Step 0 — Resolve the work tree, target, and pipeline position

The browser pass acts on the **current git work tree** (like `/bp:review` and `/bp:pr`). Resolve `WORKDIR` +
the target, then read the stage:

```bash
SCRIPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/scripts"; eval "$("$SCRIPTS/config.sh")"
FIRST="$(printf '%s' "$ARGUMENTS" | awk '{print $1}')"
if [ -n "$FIRST" ] && "$SCRIPTS/target.sh" --list | grep -qxF "$FIRST"; then
  eval "$("$SCRIPTS/target.sh" "$FIRST")"; WORKDIR="$TARGET_PATH"
  NUM="$(printf '%s' "$ARGUMENTS" | cut -s -d' ' -f2-)"
elif git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  WORKDIR="$(git rev-parse --show-toplevel)"
  eval "$("$SCRIPTS/target.sh")" 2>/dev/null || true   # best-effort TARGET_* (matches worktrees)
  NUM="$ARGUMENTS"
else
  echo "Not inside a repo and no project named."; "$SCRIPTS/target.sh" --list; exit 2
fi
[ -z "${TARGET_REPO:-}" ] && TARGET_REPO="$(git -C "$WORKDIR" remote get-url origin 2>/dev/null | sed -E 's#.*github\.com[:/]##; s#\.git$##')"
eval "$("$SCRIPTS/stage.sh" "${TARGET_NAME:-}")" 2>/dev/null || true   # STAGE_BRANCH, STAGE_ISSUE, STAGE_COMMITS, ...
BRANCH="$(git -C "$WORKDIR" branch --show-current)"
echo "workdir=$WORKDIR repo=$TARGET_REPO branch=$BRANCH demo=${TARGET_DEMO:-none} commits=${STAGE_COMMITS:-?}"
```

After this you have `$WORKDIR`, `$TARGET_REPO`, `$BRANCH`, and the stage vars. This procedure reviews
*built* work — if `$STAGE_COMMITS` is `0`, there's nothing to drive; say so and stop.

## Step 1 — Is there a web surface? (else say so and stop)

The whole feature is web-UI-only, so a repo with no web surface must **say so and stop** — never
pretend to test something. `web-surface.sh` is the shared probe (`/bp:review` uses the same one, so the
two can't drift into disagreeing about whether a repo is testable):

```bash
eval "$("$SCRIPTS/web-surface.sh" "$WORKDIR")"   # WEB_SURFACE, WEB_REASON, WEB_DEV_CMD
echo "web_surface=$WEB_SURFACE ($WEB_REASON) dev_cmd=${WEB_DEV_CMD:-?}"
```

- **`WEB_SURFACE=0`** → stop. Say: *"$TARGET_NAME has no web surface the browser pass can drive —
  nothing to do. (The browser pass is web-UI only; use `/bp:review` and `/bp:pr` as normal.)"* Do not launch
  anything, do not write a report. **This is the expected outcome on control-plane / CLI / docs repos.**
- **`WEB_SURFACE=1`** → carry on.

## Step 2 — Resolve the issue and parse its acceptance criteria

The criteria come from the issue this branch is for:

```bash
# An ISSUE handed to you by /bp:review wins — don't clobber it with $NUM/$STAGE_ISSUE, which are set in
# Step 0 and are therefore EMPTY on the leg path (you skipped that step). Deriving over the top of a
# perfectly good issue number is how the leg ends up asking a question nobody can see.
[ -n "${ISSUE:-}" ] || ISSUE="${NUM:-${STAGE_ISSUE:-}}"
[ -n "$ISSUE" ] || ISSUE="$(printf '%s' "$BRANCH" | grep -oE '^[0-9]+' || true)"   # {n}-slug branches
```

- If `$ISSUE` is still empty (a branch like `pipeline-issue-kinds` that doesn't start with a number),
  **ask which issue** rather than guessing — **unless `BT_CALLER=review`**, in which case you're a
  background subagent and the user will never see the question: return "no issue resolvable for
  branch `<branch>`" to the orchestrator and stop. Never guess an issue number.
- Fetch it and extract the acceptance criteria — the checklist under **What done looks like** (or the
  issue's acceptance-criteria section):

```bash
gh issue view "$ISSUE" -R "$TARGET_REPO"
```

Parse each `- [ ]` line under "What done looks like" into an ordered list, **verbatim** — these
strings become the report's rows and, later, the PR's test checklist, so a tester can follow one
thread from problem → evidence. If the issue has no acceptance criteria at all, say so and stop
(there's nothing to drive it against).

## Step 3 — Launch the app and get a base URL

> **Skip this entire step when `BT_BASE_URL` is set** — you're `/bp:review`'s browser leg, the app is
> already running at that URL, the user already has the paste-able link, and `BT_AUTH` records the
> session you were given. Don't start a server, don't stop one, don't re-share the URL. Go to Step 4.

Bring the app up with the **project's own run step** — don't reinvent per-repo launch:

- Prefer the repo's `/run` skill or its documented dev command (`npm run dev`, `mix phx.server`, …).
  Start it in the background and capture the port; the base URL for Playwright is
  `http://localhost:<port>` (server-side — localhost is correct here even though *you* can't open it).
- **Auth is consumed, not implemented.** Drive whatever session the app gives you: an app running
  with auth disabled (today's flag), or a pre-authenticated browser session if one exists. The browser
  pass never logs in itself. A criterion behind a login the running session can't pass is **not covered**
  (Step 4), not a failure to work around.
- **Run ONE server, with auth OFF — and give the user its URL.** Bind it to `0.0.0.0` only when this
  machine is reached from another one — `DEV_BASE_URL` is set (the environment, `.env` or `.env.local`)
  or the config names an `ssh_remote_host`; otherwise to `127.0.0.1`, since an auth-off app on every interface of a laptop is open to its whole network. This is the
  default; don't stand up a second server for automation. Two reasons it has to be one:
  **Next 16 refuses a second dev server from the same directory**, and a second one would leave the
  user testing different state from the one the evidence came from. Auth-off is what makes the run
  possible at all — a real sign-in wall (Google OAuth) is not automatable, and staging-only test-login
  routes answer 404 in dev by design.
  ```bash
  HOST=127.0.0.1; eval "$("$SCRIPTS/config.sh" 2>/dev/null)" || true
  { [ -n "${CC_SSH_REMOTE_HOST:-}" ] || [ -n "${DEV_BASE_URL:-}" ] || grep -qs '^DEV_BASE_URL=' "$WORKDIR/.env" "$WORKDIR/.env.local"; } && HOST=0.0.0.0
  AUTH_ENABLED=false <dev command> --hostname "$HOST" --port <port>
  ```
  Playwright reaches it on `http://localhost:<port>`; the user reaches the same server on the
  `DEV_BASE_URL` host + port (read `DEV_BASE_URL` from the project's `.env`; fall back to whatever host
  the user's CLAUDE.md names for reaching this machine). **Always share the paste-able user-facing URL as soon as the
  server is up** — on its own line, before driving anything. This is required, not optional: the user
  wants to click around the same build you're testing. If auth is real (you had to seed/register a
  user), share the test login too so they land on the same data. You share this URL **twice**: here at
  the start, and again at the end (Step 5). Note in the report that `auth: off` (or which test user was
  used), and treat any auth-specific criterion (roles, viewer mode, ownership gating) as **not
  covered** — auth-off can't exercise it.

Load the Playwright tools (the ToolSearch call above) if you haven't. **If no Playwright/browser MCP
is connected** (the ToolSearch finds nothing), stop and say so — capturing evidence needs the browser
integration; don't fake a run. Otherwise open the base URL with `browser_navigate` and confirm the
app rendered (`browser_snapshot`) before driving anything.

## Step 4 — Drive each criterion and capture a labelled screenshot

First read this machine's screenshot choice:

```bash
eval "$("$SCRIPTS/config.sh" 2>/dev/null)"; SHOTS="${CC_SCREENSHOTS:-local}"   # r2 | local | none
```

For **each** acceptance criterion, in order:

1. Drive the flow that exercises it with the Playwright tools (`browser_navigate`, `browser_click`,
   `browser_type`, `browser_snapshot`). **Wait with `browser_wait_for`, never a fixed sleep** — timing
   sleeps turn "it works" into "it works on a fast machine," which is worse than no evidence.
2. When the criterion is visibly satisfied, capture it:
   `browser_take_screenshot` → `tmp/browser-tests/<branch>/<n>-<slug>.png` (n = criterion number,
   slug from the criterion). One screenshot per criterion, each named for the criterion it proves.
   **`$SHOTS` is `none`** → take no shot. The receipt is what `browser_snapshot` showed, in one line,
   written in the Screenshot column as `snapshot: <what it showed>`.
3. Record the outcome:
   - **covered** — a screenshot (or, with `none`, the snapshot receipt) shows it true. Never mark
     covered without it.
   - **not covered — <reason>** — a login wall, an external service, or a flow you can't reach
     *deterministically*. Give the concrete reason. **Never mark it passing, never skip it silently.**

Drive every criterion; don't stop at the first blocker — a later one may be reachable.

## Step 4.5 — Upload the screenshots to R2 (do it here, not at PR time)

**Only when `$SHOTS` is `r2`.** `local` → skip this step and set `screenshots: local`: the shots stay
in `tmp/browser-tests/` and are named by path. `none` → skip it and set `screenshots: none`.

A screenshot on the dev box's disk is evidence nobody can look at. The user's browser runs on a
different machine, so a local path and a `localhost` URL are both unreachable — and GitHub's Camo
proxy only renders an image inline if it lives at a **publicly fetchable** URL. So the shots go up
**as soon as they exist**, not later at `/bp:pr`: that way the user can click them the moment the run
finishes, the URLs are recorded in the evidence doc, and `/bp:pr` embeds them without re-uploading
anything (or re-uploading from a stale checkout in a later session).

R2 config is **per-repo** — read from `$WORKDIR/.env.local` first, then `$WORKDIR/.env`. The shared
uploader handles config, the three upload paths, and public-URL verification:

```bash
# Honour a SHA pinned by /bp:review — both legs must describe the same commit. Only fall back to
# reading HEAD when running standalone.
SHA="${SHA:-$(git -C "$WORKDIR" rev-parse HEAD)}"
"$SCRIPTS/r2-upload.sh" --workdir "$WORKDIR" \
  --prefix "browser-tests/${TARGET_NAME:-repo}/$BRANCH/$SHA" \
  "$WORKDIR/tmp/browser-tests/$BRANCH"/*.png
# prints:  <local-path>\t<public-url>   per shot
# exit 3 = R2 not configured · 4 = no working upload path · 5 = bucket isn't public
```

**Degrade gracefully; never fail the run over it.** Whatever comes back, the local screenshots and the
report still stand:

| Exit | Meaning | Do |
|---|---|---|
| `0` | uploaded and verified `200` | record each URL in the doc's **URL** column; set `screenshots: r2` |
| `3` | no `R2_*` in this repo's env | set `screenshots: local`; say once: *"R2 not set in this repo's `.env.local`/`.env` — screenshots are local only"* |
| `4` | no `@aws-sdk/client-s3`, no `aws`, no working `wrangler` | as above, plus: `npm i -D @aws-sdk/client-s3` in the repo is the cheapest fix |
| `5` | uploaded, but the public URL 403s | the bucket has no public access (r2.dev disabled / no custom domain). Say so — don't record URLs that will render as broken images in the PR |

Don't misread a `wrangler` 403: it authenticates with `CLOUDFLARE_API_TOKEN`, **not** the R2 S3 keys,
so it fails on a token that lacks R2 write even when R2 itself is configured perfectly.

**One judgement call:** a public URL is viewable by anyone holding the link. A screenshot of a
genuinely sensitive flow — real customer data, a secret, a payment detail — should stay off R2. Keep
it local, note why in the doc, and leave that criterion to the Loom.

## Step 5 — Persist the report (the durable signal), keep the server up, and report

Write the evidence report to `tmp/browser-tests/<branch>.md`. It's a per-branch working artifact —
gitignored, never committed, never in a vault, and never written with `write_doc`. Make sure `tmp/`
is ignored first (same guard as `/bp:review`):

```bash
mkdir -p "$WORKDIR/tmp/browser-tests/$BRANCH"
if ! git -C "$WORKDIR" check-ignore -q tmp/browser-tests/.keep; then
  GI="$WORKDIR/.gitignore"
  [ -s "$GI" ] && [ -n "$(tail -c1 "$GI")" ] && printf '\n' >> "$GI"
  printf 'tmp/\n' >> "$GI"; echo "added tmp/ to .gitignore"
fi
TODAY="$(date +%F)"
```

Fill **`templates/browser-test.md`** — frontmatter (`branch`, `issue`, `tested_sha=$SHA`,
`evidence_sha=$SHA`, `tested_at=$TODAY`, `base_url`, `auth`, `screenshots`) then the per-criterion
table, **including the URL column**. Keep `tested_sha` exact: `stage.sh` reads it for freshness, and
`/bp:pr` reads the rows — criterion text, outcome, and URL — to publish the evidence. Overwrite any
existing report for this branch (latest run at the latest SHA wins).

**Leave the dev server running** — do NOT tear it down. The user almost always wants to keep clicking
around the build after the automated pass, so the server stays active when you're done.

**Everything from here to the end of this step is the standalone path. When `BT_CALLER=review`, skip
all of it** — don't close the browser, don't touch the server, don't address the user. Return your
structured summary to the orchestrator and stop: it owns the browser lifecycle, the server, and the
sign-off, and two reports for one run is noise the user has to reconcile.

Standalone: close the Playwright browser (only the browser — the server stays up), and tell the user
the dev server PID + port so they can stop it themselves when they're finished. Then report:
- One line: `N/M criteria covered, K not covered` — and name the not-covered ones with their reasons.
- **The screenshots as clickable R2 links** — one per covered criterion, labelled with the criterion.
  These are the links that actually open on the user's machine; local paths don't. With `local`, or
  R2 not configured, say so once and give the local paths instead; with `none`, the snapshot receipts.
- **Re-share the paste-able user-facing URL** (the same one from Step 3, on its own line) plus any
  test login — so the user can pick up manual testing immediately. Sharing the link at both ends is
  the rule.
- The report path and that the branch is now browser-tested at `<SHA>`.
- The way forward: **`/bp:pr`** (which embeds these screenshots into the body from the URLs already in
  the doc). Note that a new commit re-stales this evidence, exactly like a review. If you ran this
  standalone and the diff hasn't been reviewed, **`/bp:review`** covers both legs in one pass.

## How `/bp:pr` uses this

`/bp:pr` reads `tmp/browser-tests/<branch>.md` and embeds each covered criterion's recorded URL as
`![criterion](url)`, so GitHub's Camo proxy renders it **inline** in the PR body — visible to any
reviewer without the branch. The upload already happened here (Step 4.5), so `/bp:pr` normally uploads
nothing; it only falls back to `scripts/r2-upload.sh` itself for an older doc that predates the
URL column, or for images from some other source. Not-covered criteria are published as
`⛔ <criterion> — not covered: <reason>`, never buried. `/bp:pr` also **warns if the evidence is stale**
(you committed since the run), the same way it warns on a stale review.
