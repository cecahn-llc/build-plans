# Dev-database sync

**git moves code between machines. It does not move the database.** Every command that brings `origin` into a work tree can therefore leave your dev DB behind a teammate's schema — and because nothing ever says so, the gap compounds silently until an unrelated feature breaks against a schema you never applied. That is how dev boxes end up weeks out of sync.

So: **every sync moment probes the dev database, and offers to catch it up.** Not a lint, not a nicety — a stage of the sync, the same way `/bp:pr` syncs main before opening a PR.

## Where it's wired

| Command | Sync moment | Behaviour |
|---|---|---|
| `/bp:latest` | ff `main`, or merge `main` into the branch | full check + offer to apply |
| `/bp:worktree-start` | fresh tree off `origin/main`, or a PR branch | full check + offer to apply |
| `/bp:issue-start` | `checkout main && pull` before branching | full check + offer to apply |
| `/bp:pr` | merges `origin/main` into the branch | **notice only** — no prompt |

`/bp:pr` is the deliberate exception. It doesn't run the app, so interrupting a push to ask about a database helps nobody; it just says the dev DB now needs N migrations before the branch runs again.

## The probe

`scripts/migrations.sh` — one implementation, so the answer is identical wherever it's asked.

```bash
"$SCRIPTS/migrations.sh" check  "$WORKDIR" [before-ref]   # reports; never touches a database
"$SCRIPTS/migrations.sh" record "$WORKDIR"                # stamp AFTER a successful apply
```

Exit `0` nothing to do · `10` something to apply (or baseline unknown) · `2` misuse. A repo with no `migrations` entry exits `0` silently — `/bp:latest` on a docs repo stays exactly as quiet as it is today.

**Three signals, because any one alone misses real drift:**

- **ARRIVED** — migration files that landed in *this* sync (`before-ref..HEAD`). Names the teammate's files, needs no database. This is the signal that feels sufficient and isn't: decline once and it never mentions those files again.
- **UNAPPLIED** — everything since the last apply the tooling recorded. **This is the one that catches "I pulled ten times and never migrated."**
- **BRANCH-ONLY** — pending files not on `origin/main`, i.e. migrations this branch invented.

Plus the repo's own `status` command when one is configured — ground truth read from the database, which beats all three inferences. It's bounded (default 40s, `CC_MIGRATION_PROBE_TIMEOUT`) and non-fatal: a DB that isn't running degrades to the file signals rather than wedging the command.

## Rules

1. **Ask. Never auto-apply.** Migrations mutate a database; that is not something to do on someone's behalf because they ran `/bp:latest`. Show what will be applied, then ask.
2. **Dev only, never production.** The registry's `apply` is the local/dev command — `--local` for D1, the dev `DATABASE_URL` for Postgres. Getting a dev box current must never be able to reach prod. If someone wants prod migrated, that's the deploy pipeline, not this.
3. **UNKNOWN is not clean.** No recorded apply means exactly that — unknown. Report it as pending and let the idempotent runner settle it; assuming "probably fine" is how the drift started.
4. **Record only after a *successful* apply.** A marker written over a failed run is worse than no marker: it converts a loud problem into a silent one.
5. **Never bypass a failing migration.** A migration that errors is a real problem — surface the error and stop. Don't retry with force flags, don't skip the file, don't reset the database to make it go away.
6. **Say when the DB is shared.** Under `scope: repo` every work tree of that repo hits one dev database, so applying a branch-only migration from a worktree changes the schema the primary checkout is running against. Flag it before the yes.
7. **The git work stands on its own.** The sync already succeeded. A DB probe that fails, times out, or gets declined never turns a completed pull into a reported failure — report both outcomes separately.

## Registry shape

Per project in `registry.json`; absent or `null` means no database.

```json
"migrations": {
  "dir":    "db/migrations",              // repo-relative — the git signal (a directory, or one manifest file)
  "apply":  "npm run db:migrate",         // the DEV apply, run in the work tree
  "status": "mix ecto.migrations",        // optional non-mutating probe; "" if none
  "scope":  "repo",                       // repo | worktree — see below
  "note":   "…"                           // per-repo gotcha, shown verbatim before the yes
}
```

**`scope` decides where the "last applied" marker lives, and getting it wrong makes the probe lie:**

- **`repo`** — one dev DB serves every work tree (a Postgres/Neon URL in the symlinked `.env`). Marker in the git **common** dir, shared by all of them, so applying in a worktree correctly marks the primary current too.
- **`worktree`** — each work tree has its own database *file* (Cloudflare D1's local `.wrangler/state`, sqlite on disk), and that state is **not** symlinked. Marker in that work tree's own git dir, so a fresh worktree correctly reports "apply everything" instead of inheriting the primary's record for a database that doesn't exist yet.

Nothing here is derivable from anything else about the project — the runners differ in every dimension (drizzle, ecto, wrangler d1), same reasoning as `demo`.

## Adding a repo

Add the `migrations` block, then check it end to end: `scripts/migrations.sh check <path>` should name the right directory and command. Two things to get right, because both fail quietly:

- **`apply` must be the dev command.** Read it back and ask "if this ran right now, which database changes?"
- **`scope` must match how the DB is reached.** Symlinked connection string → `repo`. On-disk state inside the work tree → `worktree`. If the repo's `worktree_symlinks` don't carry the DB state, it's `worktree`.

A repo whose runner isn't wired up (`apply: ""`) is still worth an entry — the probe then reports the pending files and surfaces the `note` telling you how to apply them by hand, which beats silence.
