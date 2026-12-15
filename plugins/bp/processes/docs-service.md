# The Docs Service

**Project docs live in one docs home per project — a docs MCP server, or a folder on disk.**
Explorations, roadmaps, build plans, architecture docs, ADRs, research, prompt docs and reference
pages are read *and* written there, and nowhere else.

- **`mcp`** — a docs MCP server holds the corpus. There is no checkout to open, no folder to `Read`,
  and no file to `Grep`: everything goes through its tools.
- **`fs`** — the docs are plain markdown in the repo or a local folder. The same paths, the same
  shape and the same rules apply; you read and write the files directly.

This doc is the contract: what the corpus holds, which docs bind, how the tools behave, and how to
recover when a write is refused.

---

## Which server

With the `mcp` backend: one MCP server entry **per org**, because the org comes from that entry's
configuration and there is deliberately no call-time selector. So the project fixes the org, the org
fixes the server entry, and the entry fixes the `mcp__<server>__*` tool namespace.

Never work this out by hand. `scripts/target.sh` resolves the registry's `docs_home` and exports:

| Export | Meaning |
|---|---|
| `TARGET_DOCS_BACKEND` | `mcp` (the service) or `fs` (a plain directory) |
| `TARGET_DOCS_SERVER` | the MCP entry to call — e.g. `docs`, or `docs-<org>` when you have one per org; empty on `fs` |
| `TARGET_DOCS_PATH` | the project's prefix in the corpus, e.g. `products/my-app` |
| `TARGET_DOCS_ORG` | the org slug, for messages |

`docs_home` is either an absolute path or `docs://<org>/<collection-path>`. **A command branches on
`TARGET_DOCS_BACKEND` and never parses the URI**, so a registry full of plain paths still takes the
filesystem route and everything keeps working for anyone with no docs service at all.

**On `fs`**, the docs home is the directory itself (`$TARGET_DOCS_HOME`), and every tool below maps to
the file: `list_tree` → list the folder, `search` → `grep`, `read_doc` → `Read`, `write_doc` → write
the whole file, `move_doc` → `git mv`. There is no version token; when the folder is in a repo, git
history is the revision trail.

---

## What the corpus holds

Two homes matter to commands: `explorations/` for ideas before they are projects, and
`products/<slug>/` for each project. Both have a fixed shape:

```
explorations/                        ideas before they are projects
  index.md                           one line per exploration: status · date · promoted-to
  <slug>/index.md                    header only: question · who's asking · status · date; the push & pull under it
  <slug>/…                           anything; no required shape

products/<slug>/
  index.md                           what it is · the reading order · the authority table
  roadmap.md                         objective · key results · Now and Next feature tables (owner, size, how it moves the KRs); the human writes it
  architecture.md                    what is, where in the repo; no why, no history
  quality-policy.md                  the stage, the trade-offs, and the finding classes /bp:review applies; a class with no row escalates
  build-plans/index.md               Active · Archived, by id
  build-plans/<id>-<slug>/index.md   one per phase of work, owned by its builder; `id:` in frontmatter; written by the build-plan commands
                                     (older plans may be single files, build-plans/YYYY-MM-<slug>.md, read until archived)
  build-plans/<id>-<slug>/ledger.md  plan-local rules, every finding /bp:review left unfixed, the reconcile
  build-plans/<id>-<slug>/checkpoints/YYYY-MM-DD-slug.md   what the builder was shown and what they decided; frozen once answered
  build-plans/<id>-<slug>/decisions/YYYY-MM-DD-slug.md     the plan's ADRs, `proposed`, binding inside the plan only; promoted at completion
  decisions/index.md                 Accepted · Proposed · Superseded
  decisions/YYYY-MM-DD-slug.md       ADRs
  research/index.md                  dated list, newest first, one-line verdict each
  research/<topic>/YYYY-MM-DD-slug.md   frozen; prompt-change decision docs are the `prompts` topic
```

**Nothing else under a product.** No `open-questions.md`, `data-model.md`, `goals.md`, `overview.md`
or `release-plan.md` — every one of those was a doc that volunteered itself for narration each
sprint. Provisioning lives in the repo README, not the corpus. The shape of each file is in
`templates/`. The reading order for someone new, which `index.md` states: roadmap → architecture
→ the active build plan → ADRs as needed → research only when curious.

**The sidebar follows the reading order.** The reader sorts siblings by `sidebar.order` in the
frontmatter, undeclared last, and a folder takes its place from its `index.md`. Every product sets
roadmap `1` · architecture `2` · `build-plans/index.md` `3` · `decisions/index.md` `4` ·
`research/index.md` `5` — normative docs first, then the folders.

`type:` is one of `index` · `roadmap` · `build-plan` · `architecture` · `decision` ·
`research` · `exploration` · `policy` · `ledger` · `checkpoint`. `status:` is always one word — `exploring | shelved | promoted`,
`current | superseded`, `proposed | accepted | superseded`, `designing | open | answered`, `active`, `archived` — and a path that
goes with it has its own field: `promoted_to:`, `superseded_by:`, `supersedes:`. The frontmatter
`title` is the page heading, so no body H1.

### The authority rule

> **Code is the source of truth for what *is*. Docs are the source of truth for *why* and *what's
> next*.** When they disagree about what exists, the doc is stale — fix the doc in the PR, never
> the code.

Three tiers, declared in every product's `index.md` and in the project `CLAUDE.md`:

| Tier | Docs | What an agent does |
|---|---|---|
| **Normative** | `architecture.md` · `quality-policy.md` · `decisions/*` with `status: accepted` | follow; flag divergence; when the code moved, fix the doc in the same PR |
| **Intent** | `roadmap.md` · active `build-plans/*` — a plan's `ledger.md` rules and `decisions/*` bind inside that plan only | align to; never enforce |
| **Frozen** | `research/*` · `explorations/*` once promoted or shelved · archived build plans | read for the why; never enforce; **never edit** |

Anyone, agents included, may write an ADR with `status: proposed`. Only the human flips it to
`accepted`, and anything not `accepted` is non-binding. A reversal is a new ADR naming the old one
in `supersedes`; the old one gets `status: superseded` plus `superseded_by:` and stays.

**Research is never edited.** One round of research is one dated doc, body frozen from the day it is
written. New findings are a *new* dated doc that names this one in `supersedes`; the only edit the
old one ever takes is `status: superseded` plus `superseded_by: <path>`. The same goes for an
exploration once it is promoted or shelved — it is the record of what we thought when we started,
and its value is that it stays that.


### Write for a scan, not a read

Every doc in the corpus is read on a phone between other things. So:

- **Short paragraphs.** Two sentences at most; one is better.
- **Bullets wherever possible.** One fact per bullet. Numbered lists for real sequences.
- **Bold sub-heads** to break a section into the parts a reader looks for.
- **A small table** where rows compare along the same columns.
- **Link out for detail.** GitHub holds the history, ADRs hold the why — a doc never retells them.

A template slot that asks for "a paragraph" or "2–3 lines" is not an invitation to narrate. When a
section reads as a wall, split it.

---

## The seven tools

| You want to… | Call |
|---|---|
| see what exists / find a doc by topic | `list_tree` — once; the whole tree with descriptions. Hides `status: archived` docs by default |
| find docs containing a keyword | `search` — scope with `path` when you know the area. Also hides archived docs |
| read a doc | `read_doc` — also returns the **version token** you need to write, move or delete it |
| save a doc | `write_doc` — requires that token |
| move a doc or a folder | `move_doc` — one doc with its token, or a folder with none. Restructures and promotions only; see "Moving" |
| delete a doc | `delete_doc` — one doc, token required, **permanent**. Never from a command; see "Deleting" |
| catch up on what changed | `recent_changes` |

Orienting? `list_tree`. Hunting a specific term? `search`.

**Every tool a command calls must be in its `allowed-tools`**, spelled out in full
(`mcp__docs__read_doc`). A body that calls a tool the frontmatter omits is blocked at runtime,
and the failure looks like the model declining rather than a permission error.

---

## Reading

`read_doc` returns a short header (path, version, updated), then a line reading `<<<BODY`, then the
raw markdown **verbatim, frontmatter included**. Everything after `<<<BODY` is the document.

**Do not echo the header back when you write.** The body is the file; the header is metadata about
it.

## Citing a doc to the human

Whenever a doc is mentioned in user-facing text — a reply, an issue body, a PR description, a
comment — cite it as something the reader can **click**, never a bare path:

- **`mcp`** — the reader URL your docs service gives the doc.
- **`fs`, docs in the repo** — the doc's repo path, linked to it on GitHub.

Prefer `[the path](the URL)` so the logical path stays visible. Tool calls keep using the logical
path — the URL is for the human.

---

## Writing

`write_doc` is **compare-and-set**. Pass the `version` token that `read_doc` returned. If the
document changed since you read it, the write is refused as a `CONFLICT` and **nothing is written**.

The rule and its recovery:

1. `read_doc` immediately before `write_doc`. Not at the start of the turn — immediately before.
2. On `CONFLICT`: `read_doc` again, re-apply **your change** to the *current* body, then write with
   the new token.
3. **Never resubmit your previous body with the new token.** That is not a retry, it is a silent
   overwrite of whoever wrote in between — the one way to lose someone else's work here.

To create a new document, pass `version: "new"`.

### Send the whole file

`body` is the complete document, frontmatter block and all. The typed fields — `title`, `type`,
`status`, `owner`, `last_reviewed` — are **re-derived from the body on every write**, so you change
them by editing the frontmatter *in the body*, never by passing them as separate fields. A `title`
passed alongside a body that disagrees loses.

### Metadata

`summary` (one line: what changed and why), `issue` and `pr` are optional. They are auto-filled when
omitted and **a write is never rejected for missing them**. Include them anyway — they are what makes
the revision history readable later.

---

## Moving

`move_doc` is for **restructures and promotions** — a research folder getting its dated home, a
product renamed, a retired doc becoming a frozen research record. It is not a pipeline step: no command moves anything in the course of an issue — with one exception, `/bp:build-plan-complete <id>` completing a plan (every sprint ticked), which promotes a plan's surviving ADRs into the product's `decisions/`: a promotion, run once per plan, each move confirmed by the builder. What it does:

- **One doc needs the `read_doc` version token. A folder — `a/` → `b/` — needs none.**
- History and the version token follow the doc; only the path changes. `recent_changes` keeps the
  pre-move history under the old path.
- **Old paths do not redirect.** Reader URLs in closed issues and PRs go dead — accepted, they are
  history. Open issues and PRs that cite a moved doc get repointed in the same sitting.
- Every destination is checked before the first write, but **a folder move is not atomic**. A
  mid-way failure answers `PARTIAL` with the moved and unmoved lists; re-run the move for the
  remainder.
- The reply lists **every relative link the move broke** — body links, reference definitions,
  frontmatter `related` — in other docs *and* in the moved docs, read from the markdown AST (a path
  quoted in a code span doesn't count). **It rewrites nothing.**

So a move is not finished when the call returns. **A move ends by fixing every link the reply
lists** — `read_doc` → `write_doc` on each doc named — before the sitting ends. A `PARTIAL` reply is
worked the same way: re-run for the remainder, then fix the union of both replies' link lists.

## Deleting

`delete_doc` deletes one doc — token required, folders refused — and it is **permanent**: the
revision history goes with it, and your service's backup, if it keeps one, is the only copy.

- **No command ever calls it.** It is called by a person, in a restructure, and nowhere else.
- **Archive first.** Set `status: archived` with `write_doc`. `list_tree` and `search` hide the doc
  from then on, so agents stop reading and enforcing it the same day — and it is reversible.
- **Delete last**, and only once everything mined from the doc — ADRs, architecture lines, a README
  section — has landed and been reviewed. Archived costs nothing; deleted cannot be undone.

---

## When the service is unreachable

**Say so and stop.** There is no filesystem fallback, and this is deliberate. (This is the `mcp`
backend; on `fs` the docs are the folder, and there is nothing to reach.)

Losing doc context mid-session is the accepted cost. It is explicitly preferred to the alternative: a
stale read is silent, propagates into the work, and is discovered late — whereas an unavailable
server is obvious and recoverable. Don't relitigate this when an old checkout happens to be to hand.

The retired doc homes stay retired. Don't read them, don't write them, don't "just check" them.

---

## What never goes in the corpus

Per-branch pipeline artifacts. **Implementation plans, code reviews and sprint plans are not
documentation** and are never written with `write_doc`:

| Artifact | Where it goes |
|---|---|
| Implementation plan | the repo's gitignored `tmp/plans/`, plus a **comment** on the issue |
| Code review / browser evidence | the repo's gitignored `tmp/reviews/`, `tmp/browser-tests/` |
| Sprint plan | a **GitHub sprint issue** whose body *is* the plan |

This rule predates the service, but it matters more now: writing to the corpus is a single tool call,
which makes it **easier** to get wrong than when it meant finding a checkout and committing to it.
The test is simple — if it is tied to one branch and dies when the PR merges, it is not
documentation.

The **build plan** passes that test and the sprint **plan** does not. `build-plans/<file>.md` spans
a phase of several sprints and is the hand-off between them: the goal and why, how the work is cut and
why, the rules every sprint holds to, what must happen before the next sprint, what each shipped
sprint left behind, a brief for each unfiled one, and dated re-plan lines. Only the build-plan
commands (`/bp:build-plan-create`, `/bp:build-plan-update`, `/bp:build-plan` — the hub's ticks and its planning runs' filing — and `/bp:build-plan-complete`) write it. It links
each sprint issue and never restates the sprint's own plan.
A plan is a **folder**: its `index.md` is the plan, and beside it live the two things
from a sprint that *do* outlive the branch — `ledger.md`, where `/bp:review` appends every finding it didn't fix on the
plan's branches, and `checkpoints/`, where a checkpoint sprint writes what the
builder was shown and what they decided. The plan's own `decisions/` hold ADRs that bind inside the
plan only. `/bp:build-plan-complete <id>`, once every sprint is ticked, is how a plan ends: the ledger
reconciled (or the skip recorded), the plan's PR to `main`, then the surviving decisions promoted to the product's `decisions/` by the builder's
hand, then the folder archived in place and frozen. The review report itself stays in `tmp/`. See
`processes/issue-pipeline.md` for which command writes which doc.
