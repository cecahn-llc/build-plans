<!-- Prompt doc for a Prompt change needing the team's feedback (see processes/feedback-before-code.md).

     WHERE THIS LIVES: it is one round of research — products/<slug>/research/prompts/
     YYYY-MM-DD-<slug>.md in the docs service, written with write_doc on the server target.sh
     resolves ($TARGET_DOCS_SERVER), and listed in research/index.md in the same write. NOT committed
     to the product repo. Frozen from the day it is written: a later change to the same prompt is a
     new dated doc that names this one in `supersedes`. If the recommendation changes what a person
     sees or keeps, or a rule other features honour, the decision itself is an ADR that links here.
     Frontmatter title is the page heading — no body H1.

     Why this exists: a prompt change looks like a one-line diff and behaves like a system rewrite.
     Once it's merged, nobody can reconstruct what the prompt used to say, which alternatives were
     tried, or which regression it caused. THIS doc is that record — and the test inputs are what make
     the next change comparable to this one. Written BEFORE the change, because a PR is too late to ask.

     THIS DOC IS THE DEPTH, NOT THE ASK. Reviewers meet the change in the feedback sub-issue, with the
     current prompt, its current output, and the desired output quoted in its body; this is what they
     open for the full argument. Don't make the sub-issue a bare link to it. -->

---
title: "Prompt: <what this prompt does>"
type: research
status: current                       # current | superseded
owner: <who ran it>
last_reviewed: YYYY-MM-DD
# supersedes: research/prompts/YYYY-MM-DD-slug.md     # when this is a later round on the same prompt
# superseded_by: research/prompts/YYYY-MM-DD-slug.md  # set by the later round — the only edit this doc ever takes
---

- **Date:** YYYY-MM-DD
- **Issue:** #\<n>
- **Where it lives in code:** \<file / function — so the next person finds it>
- **Model + settings:** \<model id, temperature, etc. — the change is meaningless without them>
- **Feedback sub-issue:** #\<n> \<where the discussion happened>

## Current prompt

<!-- Verbatim, in a fenced block, with the SHA it's current as of. Not paraphrased. -->

```
[the exact current prompt]
```
As of `\<sha>`.

## Current results

[What it produces today on the test inputs — the actual outputs, or the failure. Be specific about
what's wrong or insufficient; "not great" isn't a baseline.]

## Desired result

[What good output looks like on the same inputs. Concrete enough to judge an approach against.]

## Test inputs

<!-- The inputs every approach below is run against, committed so this comparison is repeatable.
     Include at least one case that currently PASSES — a prompt change that quietly breaks a working
     case is the exact failure this catches. -->

1. \<input A — currently passes>
2. \<input B — currently fails / insufficient>
3. …

## Approaches

<!-- At least three real alternatives, each run against ALL the test inputs above. Results side by
     side so the tradeoff is visible, not asserted. -->

### Approach 1 — \<name>
```
[the prompt]
```
**Results:** [per-input outcome] · **Cost:** [tokens / latency vs current]

### Approach 2 — \<name>
…

### Approach 3 — \<name>
…

## Recommendation

[Which approach, and why — including its cost stated plainly. Note any input it still doesn't handle.]
