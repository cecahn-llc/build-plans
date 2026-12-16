<!-- PR body.

     The reader is whoever has to TEST this. Assume they did not write the code, did not read the
     plan, and may not be an engineer. Their question is "does this solve the issue, and how do I
     check?" — not "what did you change?"

     Do NOT re-narrate the implementation plan here. It already lives as a comment on the issue.
     Everything technical goes under "Notes for reviewers", at the bottom, where it doesn't stand
     between a tester and the demo. -->

<!-- PLAN ROUTE — when the PR targets a plan branch (`<prefix><id>-<slug>`, `plan/` by default) rather than main (the issue
     carries a `plan-<id>` label; /bp:pr Step 7 reads it): replace these with `Part of #<n>` lines,
     one per issue, then one line: "Targets `<plan branch>`; these issues are closed when it
     merges there." GitHub ignores closing keywords on a PR into a non-default branch, so a `Closes`
     here would neither link nor close; the repo's close-on-merge workflow reads these lines and
     closes them on merge (processes/build-plans.md §7). -->

Closes #\<n>
Closes #\<m>

<!-- CONDITIONAL — include ONLY when this PR adds new infrastructure (a dependency, service,
     framework, or tool the codebase didn't use before) or makes a one-way-door decision (a
     persisted data format, a public API shape, vendor lock-in, a schema migration). Otherwise
     delete this block entirely. It sits above everything else on purpose: an irreversible choice
     has to be read first, not discovered buried in the diff. -->

## ⚠️ New infrastructure / one-way-door decision

**What's new:** [the dependency/tool/infra added, or the irreversible decision made — one line]

- **Why it was important to add** — the problem it solves.
- **Why existing tools wouldn't work** — what we already had and why it fell short.
- **What else was considered and discarded** — alternatives weighed + why rejected.
- **A brief history of the technology** — how old it is, who created it, and why.

## What this does

[2–4 sentences in plain language, tied to the problem the issue described. Lead with what is now
possible or fixed — not with what was edited.]

## Demo

<!-- OMIT THIS WHOLE SECTION when /bp:pr's Step 6.2 gate doesn't fire — i.e. the repo's registry
     `demo` field is `none` (control-plane, docs, and tooling repos have no user-visible surface
     to film), or the change isn't user-visible (judged conversationally — see /bp:pr Step 6.2). A PR
     that never needed a video shouldn't carry an empty Demo heading where one would have gone.

     Screenshots below are welcome on any visual change, gate or no gate. -->

📹 **Loom:** \<url>

<!-- Talk through the problem, show it working end to end, and call out anything a tester should
     poke at. Until this URL is filled in, the PR stays a DRAFT — /bp:pr will not mark it ready for
     review. A novice should be able to watch this and then validate the issue.

     NO LOOM YET? Replace the \<url> placeholder above with the literal string
     `⛔ Loom required`, and open the PR as a draft. /bp:pr Step 7.4 matches that exact string to
     repair the body once the Loom lands — a body left carrying the raw \<url> placeholder can
     never be un-drafted automatically. -->

| Before | After |
|---|---|
| ![](\<url>) | ![](\<url>) |

## How to test

**Preview:** \<preview URL when the repo has one — otherwise the branch name + how to run it>

1. [Numbered steps someone can follow without knowing the codebase. Start where they actually
   start: opening the preview, signed in as whom, with what data.]
2. …

Then check each of the issue's criteria:

- [ ] \<AC 1, quoted verbatim from the issue> — *how you'll see it's true*
- [ ] \<AC 2> — *…*

## Notes for reviewers

<!-- Everything technical lives here. Omit any line that adds nothing. -->

<!-- No line for the review receipt: /bp:pr Step 7 adds it here from the review doc, after the template is filled. -->
- **Approach:** [one or two lines — the shape, not the steps]
- **Deviations from the plan or design:** [and why — or "none"]
- **Risky bits:** [what to look at hardest]
- **Follow-ups:** [deliberately deferred, with issue links]

🤖 Generated with [Claude Code](https://claude.com/claude-code)
