# bp — build plans for Claude Code

`bp` is a Claude Code plugin for working in **build plans**. A build plan is one phase of work, written down as a goal and a short list of sprints. Each sprint runs from a planned GitHub issue to a reviewed pull request, and you drive every sprint from a thread in the Claude app.

It's the same workflow I use every day, published as it is.

## Install

You need [Claude Code](https://docs.claude.com/en/docs/claude-code), `git`, the GitHub CLI (`gh`, signed in), `jq` and `python3`.

In Claude Code:

```
/plugin marketplace add cecahn-llc/build-plans
/plugin install bp@bp
```

The commands then show up as `/bp:…`: `/bp:build-plan-create`, `/bp:build-plan`, `/bp:sprint-plan`, `/bp:issue-start`, `/bp:review`, `/bp:pr` and the rest.

## Set it up

`/bp:setup` is coming in the next release. It asks where your build-plan docs should live (the only thing that's required), and which optional pieces you want: review screenshots, per-plan previews, and Remote Control threads.

Until then, copy `plugins/bp/cc.config.example.json` to `~/.claude/cc.config.json` and point its `registry` at a JSON file describing your repo. The header of `plugins/bp/scripts/config.sh` documents every field.

Build plans close their sprint issues with a small GitHub workflow. Copy `plugins/bp/templates/workflows/close-on-merge.yml` into your repo's `.github/workflows/`. It assumes plan branches are named `plan/<id>-<slug>`, the default. If you set a different `plan_branch_prefix`, change the two places it says `plan/`: the `branches:` filter and the line that reads the plan id.

## Support

**This repository offers no support.** Issues and pull requests may go unanswered, and nothing here promises a fix or a reply.

If you're a client using `bp` as part of an engagement, you get help through that engagement, not here. Ask the way we already talk.

## How it's made

Everything under `plugins/` and `.claude-plugin/` is generated from the author's own commands and published as a whole. Don't send changes to those files. They're overwritten on the next release.

## License

MIT. See [LICENSE](LICENSE).
