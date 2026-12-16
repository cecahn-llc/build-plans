---
description: Set up bp for this repo — where build-plan docs live (the only thing required) and the optional pieces (screenshots, previews, Remote Control threads). Takes an optional description and asks only what it leaves open. Run it again any time to see the setup, change a piece of it, or check for a bp update that needs a setup change.
argument-hint: "[description of your setup, e.g. \"docs in the repo, no previews\"]"
allowed-tools: Bash, Read, Write, AskUserQuestion, mcp__docs__read_doc, mcp__docs__write_doc
---

`/bp:setup` is the only `bp` command that knows about infrastructure. It records your answers, and every other command reads them. The choices it offers come from `${CLAUDE_PLUGIN_ROOT}/options.json`, the same file the bp homepage uses, so the two can't disagree.

It writes three things and nothing else:

- **The config**: `$CC_CONFIG`, else `~/.claude/cc.config.json`. Setup owns only `registry`, `capabilities.*` and `setup.*`. **Every other key stays exactly as it was.**
- **The registry**: the JSON file the config's `registry` names. Setup adds or updates this repo's entry and leaves other projects alone.
- **This repo**: the docs folder (when the docs live in the repo or a local folder) and `.github/workflows/close-on-merge.yml`.

`$ARGUMENTS` is an optional free-text description of your setup.

**Each Bash call is a fresh shell.** Step 0 saves what it finds to a small state file, and every later block starts by sourcing it, so nothing depends on a variable surviving between calls.

## Step 0 — Where everything is

```bash
OPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/options.json"
CONFIG="${CC_CONFIG:-$HOME/.claude/cc.config.json}"
for c in jq git gh python3; do command -v "$c" >/dev/null || echo "missing: $c"; done
# The main checkout, even when this runs in a git worktree: the registry names the main checkout.
GCD="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
REPO_PATH="$([ -n "$GCD" ] && dirname "$GCD" || true)"
REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || true)"
INSTALLED="$(jq -r .version "$CLAUDE_PLUGIN_ROOT/.claude-plugin/plugin.json")"
REG="$([ -f "$CONFIG" ] && jq -r '.registry // ""' "$CONFIG" || true)"
[ -n "$REG" ] || REG="~/.claude/bp/registry.json"            # an absent or empty registry → the default
case "$REG" in "~/"*) REG="$HOME/${REG#\~/}" ;; esac
ENTRY="$([ -f "$REG" ] && jq -c --arg p "$REPO_PATH" 'to_entries[] | select(.value.path == $p) | {name: .key} + .value' "$REG" 2>/dev/null | head -1)"
if [ -n "$ENTRY" ]; then NAME="$(printf '%s' "$ENTRY" | jq -r .name)"      # registered: keep its key
else
  NAME="$(basename "${REPO_PATH:-.}")"
  # a different project already holds that key → never merge into it; use owner-name instead
  if [ -f "$REG" ] && jq -e --arg n "$NAME" --arg p "$REPO_PATH" '.[$n] and .[$n].path != $p' "$REG" >/dev/null 2>&1; then
    NAME="$(printf '%s' "${REPO:-$NAME}" | tr '/' '-')"
  fi
fi
STATE="${TMPDIR:-/tmp}/bp-setup-$(id -u).env"
{ for v in OPTS CONFIG REPO_PATH REPO NAME INSTALLED REG ENTRY; do printf 'export %s=%q\n' "$v" "${!v}"; done; } > "$STATE"
echo "config=$CONFIG registry=$REG repo=${REPO:-none} path=${REPO_PATH:-none} name=$NAME installed=$INSTALLED entry=${ENTRY:-none}"
```

- **A missing tool** → name it, say `bp` needs it, and stop.
- **No `REPO_PATH`** → setup is per repo. Say to run it from inside the repo, and stop.
- **No `REPO`** (no GitHub remote, or `gh` isn't signed in) → `bp` runs sprints as GitHub issues and PRs. Say so (`gh auth login`, or add the remote), and stop.
- **`ENTRY` is set** → this repo is already registered, under the key `NAME`. A re-run updates that entry and never creates a duplicate.
- **Another project already uses the folder's name** as its key → `NAME` is `owner-repo` instead, so its entry is never touched.

## Step 1 — Is there a newer bp?

Check, but never block on it:

```bash
. "${TMPDIR:-/tmp}/bp-setup-$(id -u).env" || { echo "run Step 0 first"; exit 2; }
LATEST="$(gh api repos/cecahn-llc/build-plans/contents/plugins/bp/.claude-plugin/plugin.json --jq .content 2>/dev/null | base64 --decode 2>/dev/null | jq -r .version 2>/dev/null)"
NEWER="$(python3 -I -c 'import sys
v=lambda s: tuple(int(x) for x in s.split("."))
print(1 if v(sys.argv[2]) > v(sys.argv[1]) else 0)' "$INSTALLED" "${LATEST:-0.0.0}" 2>/dev/null || echo 0)"
echo "installed=$INSTALLED latest=${LATEST:-unknown} newer=$NEWER"
if [ "$NEWER" = 1 ]; then
  gh api repos/cecahn-llc/build-plans/contents/plugins/bp/options.json --jq .content 2>/dev/null | base64 --decode > "${TMPDIR:-/tmp}/bp-options-latest.json" 2>/dev/null
  # Settings and choices the newer release offers that this install doesn't know about:
  jq -r --slurpfile cur "$OPTS" '.settings[] as $s | ($cur[0].settings | map(select(.key == $s.key)) | first) as $c
    | if $c == null then "new setting: \($s.key) — \($s.label)"
      else ($s.choices[] | select(.value as $v | ($c.choices | map(.value) | index($v)) == null) | "new choice: \($s.key) = \(.value) — \(.label)") end' \
    "${TMPDIR:-/tmp}/bp-options-latest.json" 2>/dev/null
fi
```

- **`latest=unknown`** (offline, rate-limited, no access) → one line: *couldn't check for a bp update*. Carry on.
- **`newer=0`** → say nothing, or one line that it's current.
- **`newer=1`** → say plainly: *bp `<latest>` is out, and you have `<installed>`.* Give the update:
  ```
  /plugin marketplace update bp
  /plugin install bp@bp
  ```
  Then restart Claude Code. If the jq listed anything, say: *the new release adds setup choices this setup doesn't cover. Run `/bp:setup` again after updating:* and name each one. Then carry on with this setup as it is.

## Step 2 — Already set up? Show it, and ask what to change

**With an `ENTRY`**, show the setup for this repo in plain terms, one line per setting, using the options file's labels rather than raw values:

```bash
. "${TMPDIR:-/tmp}/bp-setup-$(id -u).env" || { echo "run Step 0 first"; exit 2; }
jq -n --argjson e "$ENTRY" --slurpfile cfg "$CONFIG" --slurpfile o "$OPTS" '
  # what config.sh does with an absent key: screenshots local, previews none, remote_control false
  {screenshots: "local", previews: "none", remote_control: false} as $def |
  ($cfg[0].capabilities // {}) as $cap | ($cfg[0].setup.declined // {}) as $dec |
  "Docs: \($e.docs_home)",
  ($o[0].settings[] | select(.key != "docs") | . as $s
    | (if ($cap | has($s.key)) then $cap[$s.key] else $def[$s.key] end) as $v
    | ($s.choices | map(select(.value == $v)) | first) as $ch
    | "\($s.label): \(if $ch then $ch.label else "\($v) (unknown — treated as the default)" end)\(if ($cap | has($s.key)) then "" else " (the default)" end)\(if $dec[$s.key] then " — declined \($dec[$s.key]), change any time" else "" end)")' -r
```

Then one AskUserQuestion: **Keep it as it is** (Recommended), or change **Docs**, **Screenshots**, **Previews** or **Remote Control**. Since one question holds at most four options, put the change options in the order the user is most likely to want, and *Other* covers the rest.

- **Keep it** → still run Step 5's checks (the folder and the workflow exist), then Step 6. Write nothing else.
- **A change** → ask only that setting (Step 3's question for it), then Steps 4–6. The description in `$ARGUMENTS`, if any, also counts as a change request: apply what it settles, and ask about nothing else.

**With no `ENTRY`**, this is a first setup → Step 3.

## Step 3 — Settle what the description says, ask the rest

Read `$ARGUMENTS` against the options file: each setting's `label`, each choice's `label` and `explain`. Settle every setting the description clearly answers ("docs in the repo" → docs `repo`; "no previews" → previews `none`; "R2 for screenshots" → screenshots `r2`). **Never guess past it.** A setting the description doesn't mention is asked about.

Say what you took from the description in one line. Then ask each unsettled setting, **one AskUserQuestion per setting, in the options file's order**. The question is the setting's `label` plus its `explain`. The options are its choices, each with its `explain` and what it `needs`, and the recommended choice comes first, marked *(Recommended)*.

- **docs** is required: there is no "skip".
  - `repo` → `$REPO_PATH/docs`. If the description named another folder in the repo ("docs in `handbook/`"), use that.
  - `folder` → ask for the absolute path (Other). Expand `~`.
  - `server` → ask for the address, `docs://<org>/<path>`. Say plainly that the server must be registered in Claude Code as an MCP server named **`docs`**, because the commands call `mcp__docs__*`. Setup doesn't check the connection.
  - `other` → take their description, map it to the closest of the three, and say which and why. A wiki or a tool with no MCP server is usually a `folder` they sync themselves.
- **An optional setting declined** means the user picks the off choice (`none`, or `false`) and says they don't want it. When the user picks an off choice that isn't the recommended one, or says "no" / "skip" / "not now", **record it as declined** (Step 4). Picking the recommended off choice (previews `none`) is a choice, not a decline.
- **A setting declined earlier** (`setup.declined` has it) is not asked again on a first-setup path. Re-running with a change request for that setting is how to switch it on.
- **Choices that need something** (`r2`, `cloudflare`) are recorded as asked. Then name what they need (the choice's `needs`) as a follow-up. Setup doesn't provision anything.

## Step 4 — Write the config and the registry (merge, never overwrite)

Fill the values, then run this. The values are `DOCS_HOME` (an absolute path or a `docs://` address), each capability (`SHOTS`, `PREVIEWS`, `RC` as `true`/`false`; leave one unset to keep its current value) and `DECLINED` (space-separated setting keys declined in this run, may be empty):

```bash
. "${TMPDIR:-/tmp}/bp-setup-$(id -u).env" || { echo "run Step 0 first"; exit 2; }
TODAY="$(date +%F)"
mkdir -p "$(dirname "$CONFIG")"
[ -f "$CONFIG" ] || echo '{}' > "$CONFIG"
CFG_NEW="$(mktemp)"
jq --arg reg "$REG" --arg shots "${SHOTS:-}" --arg prev "${PREVIEWS:-}" --arg rc "${RC:-}" \
   --arg declined "${DECLINED:-}" --arg today "$TODAY" '
  .registry = (if (.registry // "") == "" then $reg else .registry end)
  | (if $shots != "" then .capabilities.screenshots = $shots else . end)
  | (if $prev  != "" then .capabilities.previews    = $prev  else . end)
  | (if $rc    != "" then .capabilities.remote_control = ($rc == "true") else . end)
  # a piece declined now gets a date; a piece switched on loses its declined entry
  | reduce ($declined | split(" ") | map(select(. != ""))[]) as $k (.; .setup.declined[$k] = $today)
  | (if $shots != "" and $shots != "none" then del(.setup.declined.screenshots)    else . end)
  | (if $prev  != "" and $prev  != "none" then del(.setup.declined.previews)       else . end)
  | (if $rc    == "true"                  then del(.setup.declined.remote_control) else . end)
  | (if (.setup.declined? // {}) == {} then del(.setup.declined) else . end)
  | (if (.setup? // {}) == {} then del(.setup) else . end)' "$CONFIG" > "$CFG_NEW" && mv "$CFG_NEW" "$CONFIG"
REG="$(jq -r .registry "$CONFIG")"; case "$REG" in "~/"*) REG="$HOME/${REG#\~/}" ;; esac
mkdir -p "$(dirname "$REG")"; [ -f "$REG" ] || echo '{}' > "$REG"
REG_NEW="$(mktemp)"
jq --arg n "$NAME" --arg repo "$REPO" --arg path "$REPO_PATH" --arg docs "${DOCS_HOME:-}" '
  # an unset DOCS_HOME keeps the current docs_home: a capability-only change never erases it
  .[$n] = ((.[$n] // {}) + {repo: $repo, path: $path, docs_home: (if $docs == "" then (.[$n].docs_home // "") else $docs end)})
  | .[$n].profile = (.[$n].profile // "personal")' "$REG" > "$REG_NEW" && mv "$REG_NEW" "$REG"
echo "config:"; jq '{registry, capabilities, setup}' "$CONFIG"
echo "registry entry:"; jq --arg n "$NAME" '.[$n]' "$REG"
[ -n "$(jq -r --arg n "$NAME" '.[$n].docs_home // ""' "$REG")" ] || echo "STOP: no docs_home — set DOCS_HOME and run this step again"
```

- On a re-run with **Keep it**, skip this step entirely.
- On a change, set only the variable for the setting that changed. Leave `DOCS_HOME` unset unless docs is what changed: an unset one keeps the entry's current `docs_home`.
- The registry update keeps every other field of the entry (a plan-branch prefix, environments, anything added by hand).

## Step 5 — The docs folder and the close-on-merge workflow

**The docs folder** (`repo` and `folder` only; a `docs://` home has nothing on disk):

```bash
. "${TMPDIR:-/tmp}/bp-setup-$(id -u).env" || { echo "run Step 0 first"; exit 2; }
DOCS_HOME="$(jq -r --arg n "$NAME" '.[$n].docs_home' "$(jq -r .registry "$CONFIG" | sed "s#^~/#$HOME/#")")"
case "$DOCS_HOME" in
  docs://*) echo "docs on a server: check its build-plans index (below)" ;;
  *) mkdir -p "$DOCS_HOME/build-plans"
     if [ ! -f "$DOCS_HOME/build-plans/index.md" ]; then
       # the template, with its leading comment stripped
       python3 -I -c 'import re,sys; t=open(sys.argv[1]).read(); sys.stdout.write(re.sub(r"\A<!--.*?-->\n", "", t, flags=re.S))' \
         "$CLAUDE_PLUGIN_ROOT/templates/build-plans-index.md" > "$DOCS_HOME/build-plans/index.md"
       echo "created $DOCS_HOME/build-plans/index.md"
     fi ;;
esac
```

Fill its `owner` with the git user's name (`git config user.name`) and `last_reviewed` with today's date.

**A docs server** (`docs://<org>/<path>`) has nothing on disk, but `/bp:build-plan-create` edits the plans index, so it has to exist there too. `read_doc` `<path>/build-plans/index.md` on the `docs` server. If it's not found, `write_doc` it with `version: "new"`: the template above with its leading comment stripped, `owner` and `last_reviewed` filled. If the server isn't connected, say so: the index needs creating before the first plan, and setup's other writes still stand.

**The workflow** closes a sprint's issues when its PR merges into the plan's branch. Render it for this repo's plan-branch prefix (`plan/` unless the registry entry sets `plan_branch_prefix`):

```bash
. "${TMPDIR:-/tmp}/bp-setup-$(id -u).env" || { echo "run Step 0 first"; exit 2; }
REG="$(jq -r .registry "$CONFIG" | sed "s#^~/#$HOME/#")"
PFX="$(jq -r --arg n "$NAME" '.[$n].plan_branch_prefix // "plan/"' "$REG")"
[ -n "$PFX" ] || { echo "STOP: empty plan-branch prefix"; exit 2; }
WF="$REPO_PATH/.github/workflows/close-on-merge.yml"; NEW="$(mktemp)"
P="$PFX" python3 -I -c 'import os,sys
p=os.environ["P"]; t=open(sys.argv[1]).read()
t=t.replace("branches: [\x27plan/**\x27]", "branches: [\x27%s**\x27]" % p).replace("s#^plan/([^-/]+)", "s#^%s([^-/]+)" % p)
sys.stdout.write(t)' "$CLAUDE_PLUGIN_ROOT/templates/workflows/close-on-merge.yml" > "$NEW"
mkdir -p "$(dirname "$WF")"
if [ ! -f "$WF" ]; then cp "$NEW" "$WF" && echo "added .github/workflows/close-on-merge.yml"
elif cmp -s "$NEW" "$WF"; then echo "close-on-merge workflow: up to date"
else echo "close-on-merge workflow differs:"; diff -u "$WF" "$NEW"; fi
```

- **Differs** → show the diff, and ask before replacing it: *Replace it* (Recommended, when the diff only reflects a newer `bp`) or *Keep mine*.
- Setup doesn't commit anything. Say the folder and the workflow are new files to commit with the next change, and that the workflow only runs once it's on the repo's default branch.

## Step 6 — Check it resolves, and hand off

```bash
. "${TMPDIR:-/tmp}/bp-setup-$(id -u).env" || { echo "run Step 0 first"; exit 2; }
SCRIPTS="$CLAUDE_PLUGIN_ROOT/scripts"
eval "$("$SCRIPTS/config.sh")" && eval "$("$SCRIPTS/target.sh" "$NAME")" \
  && echo "resolves: $TARGET_NAME → $TARGET_REPO · docs $TARGET_DOCS_BACKEND at $TARGET_DOCS_HOME · screenshots $CC_SCREENSHOTS · previews $CC_PREVIEWS · remote control $CC_REMOTE_CONTROL"
```

- **It fails** → show the error. The config or registry is wrong, and setup's job isn't done. Fix what it names, then re-run this step.
- **It resolves** → summarize in plain terms: where the docs live, what's on and off (declined pieces named as *change any time with `/bp:setup`*), what any chosen piece still needs, and the new files to commit. Then the next step:
  ```
  /bp:build-plan-create "<what the first plan is about>"
  ```
