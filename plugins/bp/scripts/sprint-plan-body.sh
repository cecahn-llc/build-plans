#!/usr/bin/env bash
# A sprint's implementation plan lives in its sprint issue's body, under the batch (#150; plan 2's ADR "the
# sprint issue is the sprint's plan"). /bp:issue-start writes it there in sprint mode — never a plan comment —
# and a re-plan replaces it in place; GitHub's edit history is the trail. Single issues and sub-issues keep
# their bodies as problem statements, with the plan as a comment.
#
#   sprint-plan-body.sh merge <body-file> <plan-file>    # the body with the plan section put in (stdout)
#   sprint-plan-body.sh write <owner/repo> <issue> <plan-file>   # read the live body, merge, gh issue edit
#
# The section sits between <!-- cc-plan --> markers, after everything the batch's body already says, so
# the problem, the order and the decisions stay first, and a second write replaces rather than appends.
set -euo pipefail
die() { echo "sprint-plan-body: $*" >&2; exit 2; }

merge() {   # merge <body-file> <plan-file>
  BODY="$1" PLAN="$2" python3 -I - <<'PY'
import os, re, sys
body, plan = open(os.environ["BODY"]).read(), open(os.environ["PLAN"]).read().strip("\n")
o, c = "<!-- cc-plan -->", "<!-- /cc-plan -->"
section = f"{o}\n## Implementation plan\n\n{plan}\n{c}"
pat = re.compile(re.escape(o) + r".*?" + re.escape(c), re.S)
out = pat.sub(lambda m: section, body, count=1) if pat.search(body) else body.rstrip("\n") + "\n\n---\n\n" + section + "\n"
sys.stdout.write(out if out.endswith("\n") else out + "\n")
PY
}

case "${1:-}" in
  merge) [ -f "${2:-}" ] && [ -f "${3:-}" ] || die "merge needs a body file and a plan file"; merge "$2" "$3" ;;
  write)
    [ -n "${2:-}" ] && [ -n "${3:-}" ] && [ -f "${4:-}" ] || die "write needs <owner/repo> <issue> <plan-file>"
    B="$(mktemp "${TMPDIR:-/tmp}/sprint-body.XXXXXX")"; N="$(mktemp "${TMPDIR:-/tmp}/sprint-body.XXXXXX")"
    trap 'unlink "$B" 2>/dev/null; unlink "$N" 2>/dev/null; true' EXIT
    gh issue view "$3" -R "$2" --json body --jq .body > "$B" || die "couldn't read #$3's body"
    merge "$B" "$4" > "$N"
    gh issue edit "$3" -R "$2" --body-file "$N" >/dev/null || die "couldn't write #$3's body"
    echo "https://github.com/$2/issues/$3"
    ;;
  *) die "usage: sprint-plan-body.sh merge <body> <plan> | write <owner/repo> <issue> <plan>" ;;
esac
