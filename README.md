# bp — build plans for Claude Code

`bp` is a Claude Code plugin for working in **build plans**. A build plan is one phase of work, written down as a goal and a short list of sprints. Each sprint runs from a planned GitHub issue to a reviewed pull request, and you drive every sprint from a thread in the Claude app.

It's the same workflow I use every day, published as it is.

## Install

You need [Claude Code](https://docs.claude.com/en/docs/claude-code), `git`, the GitHub CLI (`gh`, signed in), `jq`, `python3` and `tmux`.

In Claude Code:

```
/plugin marketplace add cecahn-llc/build-plans
/plugin install bp@bp
```

**Installed before the first release?** Your marketplace is still pinned to the pre-release branch. Remove it, add it again, then install as above:

```
/plugin marketplace remove bp
/plugin marketplace add cecahn-llc/build-plans
```

The commands then show up as `/bp:…`: `/bp:build-plan-create`, `/bp:build-plan`, `/bp:sprint-plan`, `/bp:issue-start`, `/bp:review`, `/bp:pr` and the rest.

## Set it up

In your repo, run:

```
/bp:setup
```

Or describe your setup and it asks only what you left out, e.g. `/bp:setup "docs in the repo, no previews"`.

The only required choice is **where your build-plan docs live**: in the repo, a local folder or Obsidian vault, or a docs server. Everything else is optional, and each optional piece has a fallback: review screenshots (on disk, Cloudflare R2, or none), per-plan previews (none, or Cloudflare), and Remote Control threads in the Claude app (or plain terminal sessions).

Setup writes your answers to `~/.claude/cc.config.json` (or `$CC_CONFIG`), adds the repo to the registry, creates the docs folder if it lives in the repo, and installs the small GitHub workflow that closes a sprint's issues when its PR merges. Commit the new files.

**Run it again any time.** It shows how the repo is set up and lets you change any piece. It also tells you when a newer `bp` release needs a setup change. Setup never touches settings it doesn't own. If you turn down an optional piece, it remembers, and `/bp:build-plan` mentions it at most once a month.

## Support

**This repository offers no support.** Issues and pull requests may go unanswered, and nothing here promises a fix or a reply.

If you're a client using `bp` as part of an engagement, you get help through that engagement, not here. Ask the way we already talk.

## How it's made

Everything under `plugins/` and `.claude-plugin/` is generated from the author's own commands and published as a whole, except `/bp:setup` (`plugins/bp/commands/setup.md`) and its options file (`plugins/bp/options.json`), which are written here by hand, like this README, the LICENSE and the homepage (`index.html`). Don't send changes to the generated files. They're overwritten on the next release.

## License

MIT. See [LICENSE](LICENSE).
