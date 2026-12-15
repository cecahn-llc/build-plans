---
description: Create a well-formed GitHub issue in any registered repo, with analysis and clarifying questions. Target-aware — run from the hub against any project, or from inside a repo.
argument-hint: "[project] [description]"
allowed-tools: Bash, Read, Grep, Glob, mcp__docs__list_tree, mcp__docs__search, mcp__docs__read_doc
---

## Step 0 — Resolve the target repo (every orchestration skill starts here)

The first whitespace-delimited token of `$ARGUMENTS` *may* be a registered project name. Decide the target:

```bash
SCRIPTS="${CLAUDE_PLUGIN_ROOT:?run this through the installed bp plugin}/scripts"; eval "$("$SCRIPTS/config.sh")"
FIRST="$(printf '%s' "$ARGUMENTS" | awk '{print $1}')"
if "$SCRIPTS/target.sh" --list | grep -qxF "$FIRST"; then
  eval "$("$SCRIPTS/target.sh" "$FIRST")"   # explicit target; rest of $ARGUMENTS is the description
  DESC="$(printf '%s' "$ARGUMENTS" | cut -s -d' ' -f2-)"
else
  eval "$("$SCRIPTS/target.sh")" || { "$SCRIPTS/target.sh" --list; exit 2; }  # resolve from cwd
  DESC="$ARGUMENTS"
fi
```

If the resolver exits non-zero (you're in the hub with no project named and cwd isn't a registered repo), show the project list and ask which one. After this step you have `$TARGET_NAME $TARGET_PATH $TARGET_REPO $TARGET_PROFILE` and `$DESC`.

All git/gh below targets the resolved repo: `gh ... -R "$TARGET_REPO"`, `git -C "$TARGET_PATH" ...`.

## Step 1 — Gather context for that repo

```bash
gh issue list -R "$TARGET_REPO" --limit 5 --json number,title,labels
gh label list -R "$TARGET_REPO" --json name -q '[.[].name] | join(", ")'
git -C "$TARGET_PATH" log --oneline -5
```

## Step 2 — Gather the core idea

If `$DESC` is empty, ask: "What issue would you like to create in **$TARGET_NAME**?" The user typically dumps raw info — your job is to shape it into a clear, actionable issue.

## Step 3 — Analyze before writing

- Review related code in `$TARGET_PATH` if relevant (search affected files, existing patterns).
- Check recent issues to avoid duplicates: `gh issue list -R "$TARGET_REPO" --search "..."`.
- Think: what is the problem/need, what would success look like, what's the scope?

## Step 4 — What does this need feedback on, before code?

**Read `${CLAUDE_PLUGIN_ROOT}/processes/feedback-before-code.md` once** — it's the model. Don't restate it; apply it. There are **no `kind:*` / `needs:*` labels** and no template selection: every issue uses the one lean body template (`${CLAUDE_PLUGIN_ROOT}/templates/issue.md`, Step 6). The only question here is whether this change carries a decision the team should weigh in on **while it's still cheap to change** — because a PR is too late to ask.

**Ask conversationally** — say what you think and why, so the user can correct it. Most issues need **none** of this; don't manufacture it.

| Area | It applies when the change… | What reviewers would need to see |
|---|---|---|
| **Design** | changes something a person looks at, and it isn't already settled with a picture | screenshots per state, a Loom of the flow, or a `.pen` export — including the alternatives |
| **Architecture** | brings in a new service, provider, or major dependency | a diagram of where it sits, cost, what it exposes, the alternatives and why each lost |
| **Schema** | changes the data model, a contract, or needs a migration | the shape before/after, what reads it today, the migration + back-compat story |
| **Prompt** | changes what we say to a model | the current prompt and its current output, the output we want, the approaches weighed |

Don't over-flag: a copy fix on an existing screen isn't a Design area, a new screen is; a query tweak that doesn't change the shape isn't a Schema area, a new column with a migration is. **If the picture / the shape / the prompt is already in hand, that *is* the artifact — attach it and move on.**

For each area that does apply, do these three things and nothing more:

1. **Name it** — one line on what's actually being decided.
2. **Ask how they plan to get feedback on it.** Take the answer as given and write it down verbatim in spirit. **Never propose a reviewer, a name, a role, or a channel**, and never infer one from the repo, the git log, or the org — guessing a person is the failure this replaced.
3. **Offer to open a feedback sub-issue** for it (Step 7.5). Create nothing without an explicit yes. If they'd rather handle it another way, that's a complete answer — record it and move on.

Each area that applies becomes one bullet-group in the body's **Feedback needed** section (Step 6). More than one can apply. There are no labels to bootstrap here anymore.

## Step 5 — Ask clarifying questions (only if they'd change scope)

Ask 1–2 questions **only if** the answers would meaningfully change the issue's scope or direction. Skip if clear. Good candidates: the appetite (is this worth a day or an hour?), a constraint you'd otherwise guess at, or which of two problems is actually the one being reported.

## Step 6 — Draft the issue from the body template

**Read `${CLAUDE_PLUGIN_ROOT}/templates/issue.md`** (the one body template — there are no per-kind variants) and fill it. The HTML comments in it are instructions to you — strip them from what you actually post. Fixing a bug? The template says how to swap the job story for a repro block. The template is the format; these are the rules that make it land:

**Make it arguable, not just readable.** Concrete enough that someone can disagree with it — that's the bar, and it cuts both ways. *Do* say what will be different: which surfaces the change lands on and what else has to move. *Don't* write implementation steps — no file paths, no function names, no "then refactor X"; the plan comes later at `/bp:issue-start` and lands as a *comment*. Two tests, and the body has to pass both: **a teammate who has never opened the codebase can follow it**, and **someone who has could pick it up.** Fail the first and it gets rubber-stamped; fail the second and it sits in the backlog collecting clarifying questions.

**Frame it problem-first, then say what you'd do.** If the raw input is solution-first ("add a Redis cache", "implement Google OAuth"), **push back**: ask what user-facing problem it solves and reframe around that. The problem is the contract — the issue stays **rejectable when it's technically done but the user's problem isn't solved**. The solution sketch is your *proposal against that contract*, not a substitute for it. Even for deeply technical work, name the user — there the "user" is a teammate (the developer, the on-call, the reviewer).

**The solution sketch is required.** It was previously optional *and* gated on having an image, which meant in practice it was always dropped — and an issue with no stated direction is one nobody can argue with. Write it at fat-marker level, then fill both lines:

- **Lands on** — Infrastructure · Data · Prompts · UX. `none` is a real and useful answer: it tells a reviewer what they *don't* have to check.
- **Downstream impact** — who else has to change or degrade (another tool reading the same data, a route others call, a config key, an export). A guarantee you're promising *not* to break isn't this — that's a **No-go**.

An image (screenshot, sketch, `.pen` export, prototype URL) makes the section much stronger and is welcome, but its absence is no longer a reason to omit it. If the work changes a visual surface and the design isn't settled, that's a **Design** area in Feedback needed — the sketch then says what we're going to decide rather than what we decided. If you can't write this section at all, the issue isn't ready: say so instead of guessing.

**Considered and eliminated, and Devil's advocate, are both required.** They record the thinking that otherwise happens in conversation and evaporates. *Considered and eliminated* is what gives a reader somewhere to push — "you considered Y, here's why I still prefer it" — instead of reopening everything in the comments. *Devil's advocate* is the honest case against: why this might not be worth doing, the cheaper thing that might get most of the value, or what has to be true for it to pay off and whether we actually know it. If you considered nothing and can mount no counter-case, don't skip the sections — go back to Step 3, because the problem hasn't been thought through yet.

**The Feedback needed section is where Step 4 lands.** If it surfaced a Design / Architecture / Schema / Prompt area, fill the `## Feedback needed` section — the area, how the author said they're getting feedback, and the sub-issue number once Step 7.5 opens one (`not opened yet` until then). Most issues need none; delete the section then. **No person's name appears in it and nothing `@`-mentions anyone** — the section records where the conversation is happening, it doesn't summon anybody. No `kind:*` / `needs:*` labels are involved.

**Acceptance criteria are Given/When/Then**, and checkable from the outside by someone who didn't build it. These get quoted verbatim into the plan's mapping table and again into the PR's test checklist, so they're worth getting right here.

**The `## Appetite` in the body is the size** (XS–XL).

**Title guidance: name the change, in the imperative, at the altitude of the outcome.** Start with a verb and say what we'll *do*, not what's wrong. A title is read in a **list** — a notification, `gh issue list` — where it's scanned rather than read, and it becomes the branch name (`{number}-{slug}`) and usually the PR title too. A symptom sentence produces `289-sign-in-leads-with-a-legal-checkbox`.

- ✅ `Lead sign-in with one field for email or phone`
- ❌ `Sign-in leads with a legal checkbox, and the email/phone toggle reads as dead buttons` *(names the symptom; the reader must open the issue to learn what we're doing)*
- ✅ `Implement sign in with phone, email, and Google`
- ❌ `Implement Google OAuth and OTP for phone and email` *(jargon — name the outcome, not the mechanism)*

Keep it scannable, roughly 60 characters, and leave the technical detail in the body. **Two exceptions:** a **bug** keeps its symptom (`The last intake answer can be missing from your situation summary`) because the fix isn't decided yet and naming one pre-empts the investigation; **investigation work** is still verb-first (`Find out why intake questions go unanswered`) — finding something out is a change to what we know.

**Use it as a diagnostic.** If you can't write a verb-first title for a non-bug, the solution sketch isn't settled — go back and settle it rather than falling back on a symptom title. That's the cheapest early warning that an issue isn't ready to be picked up.

Show the draft and ask: "Does this look right, or would you like to adjust anything?" State any feedback areas you flagged in the same breath — that's the part most worth correcting, and the reasoning behind it is invisible in the body. Say your **devil's advocate** out loud too: if you think the issue might not be worth doing, that's a conversation to have now, not a paragraph to bury.

## Step 7 — Create the issue

```bash
BODY="$(mktemp -t issue-body)"        # write the filled template here, then:
URL="$(gh issue create -R "$TARGET_REPO" --title "..." --body-file "$BODY" [--label "<other>"])"
NUM="${URL##*/}"; echo "#$NUM — $URL"
```

Write the body to a scratch file rather than inlining it — issue bodies contain backticks, `$`, and fenced blocks that shell quoting mangles. **No `kind:*` / `needs:*` labels** — a feedback area lives in the body's Feedback needed section, not a label. Add any other repo labels from Step 1 that genuinely fit.

## Step 7.5 — Open the feedback sub-issues (only the ones they said yes to)

For each area from Step 4 the user agreed to open, create a sub-issue of `#$NUM` carrying the review packet. **Read `${CLAUDE_PLUGIN_ROOT}/templates/feedback-issue.md`** and fill it: what's being decided, what to look at (or what it's waiting on), the specific questions, what's already ruled out.

It's being opened now, at identification time, so the team can see the decision coming — which means it usually starts as **Not ready yet**, and its Status section has to say so plainly and say what it's waiting on. That line is the whole reason opening early is safe.

```bash
gh label create feedback -R "$TARGET_REPO" --color 0e8a16 --description "Feedback sub-issue — a decision needing the team's eyes before code" 2>/dev/null || true
FB="$(mktemp -t feedback-body)"        # write the filled template here, then:
FURL="$(gh issue create -R "$TARGET_REPO" --title "<Area> feedback: <what's being decided>" --body-file "$FB" --label feedback)"
FNUM="${FURL##*/}"
CID="$(gh api "/repos/$TARGET_REPO/issues/$FNUM" --jq .id)"
gh api -X POST "/repos/$TARGET_REPO/issues/$NUM/sub_issues" -F sub_issue_id="$CID" --jq '.number' \
  && echo "  #$FNUM attached to #$NUM" || echo "  ⚠️ opened #$FNUM but could not attach it to #$NUM"
```

**The `feedback` label is load-bearing, not classification.** It's what tells `/bp:issue-start` these children produce an artifact and a decision rather than a diff — so they're worked first, as Phase 0, and are **never** closed by the PR. (Same mechanism as `/bp:sprint-plan`'s `sprint` label; the `kind:*` / `needs:*` ban is about classifying *work*, which this isn't.)

Then edit the parent's Feedback needed section to replace `not opened yet` with `#$FNUM`.

**No `--assignee`. No `@`-mention anywhere in the body or title. No comment posted on any issue, and no notification of any kind.** Hand the user the URL and stop — sharing it is theirs to do, when they judge it's ready and with whoever they choose. If they ask you who should look at it, say you don't know the team's roster and it's their call.

Say the lifecycle once, in a line, so it isn't a mystery: **fill it in → share it → close it when the decision is made.** Closing is what tells the rest of the pipeline the conversation happened (`/bp:issue-start` reads it before planning the code steps); an open one means a decision is still out for comment.

## Step 8 — Offer to start work

This is the **Define** stage of `${CLAUDE_PLUGIN_ROOT}/processes/issue-pipeline.md`; the next stage is **Start** (`/bp:issue-start`, which branches in place). If the issue needs feedback on anything, that's not a blocker — `/bp:issue-start` turns it into Phase 0 of the plan, ahead of any code. If a feedback sub-issue was opened, remind the user in one line that it's theirs to fill, share, and close — and that `/bp:issue-start` will pick it up as Phase 0.

Ask: "Do you want to start working on this in **$TARGET_NAME** now?"
- **Yes** → run `/bp:issue-start $TARGET_NAME {number}`.
