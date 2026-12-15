#!/usr/bin/env bash
# The review receipt (#147): one line in a PR's body naming the commit a /bp:review covered and what it found,
# so GitHub records that a sprint was reviewed — the review doc itself stays in the repo's gitignored tmp/.
# /bp:pr writes it; /bp:build-plan-complete checks every merged sprint PR of the plan for it.
#
#   review-receipt.sh line  <review-doc>             # print the marked receipt line from the doc's frontmatter
#   review-receipt.sh apply <body-file> <line>       # put the line into a PR body file: replace, else insert
#   review-receipt.sh check <body-file> <head-sha>   # RECEIPT ok|none|mismatch <sha7> — against the PR's head
#
# The line sits between <!-- cc-review-receipt --> markers, so an update replaces it rather than adding another,
# and a check never mistakes prose for it. Counts a doc predates (findings_important, findings_nits) print "?".
set -euo pipefail

OPEN='<!-- cc-review-receipt -->' CLOSE='<!-- /cc-review-receipt -->'
die() { echo "review-receipt: $*" >&2; exit 2; }

field() {   # field <doc> <key> — the frontmatter value, or "?" when the doc doesn't carry it
  local v
  v="$(awk -v k="$2" 'NR==1 && $0=="---" {fm=1; next} fm && $0=="---" {exit} fm && index($0, k":")==1 {sub("^"k":[[:space:]]*", ""); gsub(/"/, ""); print; exit}' "$1")"
  [ -n "$v" ] && printf '%s' "$v" || printf '?'
}

case "${1:-}" in
  line)
    DOC="${2:-}"; [ -f "$DOC" ] || die "no review doc at '${DOC}'"
    SHA="$(field "$DOC" reviewed_sha)"; [ "$SHA" != "?" ] || die "the review doc has no reviewed_sha — /bp:review again"
    BL=""; [ "$(field "$DOC" blocked)" = true ] && BL=" · **blocked**"
    printf '%s**Review:** `%s` · blocking %s · deferred %s · nits %s · criteria %s/%s verified%s%s\n' \
      "$OPEN" "${SHA:0:7}" "$(field "$DOC" findings_important)" "$(field "$DOC" findings_deferred)" \
      "$(field "$DOC" findings_nits)" "$(field "$DOC" criteria_verified)" "$(field "$DOC" criteria_total)" "$BL" "$CLOSE"
    ;;
  apply)
    BODY="${2:-}" LINE="${3:-}"; [ -f "$BODY" ] && [ -n "$LINE" ] || die "apply needs a body file and the line"
    BODY="$BODY" LINE="$LINE" OPEN="$OPEN" CLOSE="$CLOSE" python3 -I - <<'PY'
import os, re
p, line, o, c = os.environ["BODY"], os.environ["LINE"], os.environ["OPEN"], os.environ["CLOSE"]
s = open(p).read()
pat = re.compile(re.escape(o) + r".*?" + re.escape(c), re.S)
if pat.search(s):
    s = pat.sub(lambda m: line.strip(), s, count=1)            # an update: the old receipt is replaced, never a second
else:
    bullet = "- " + line.strip() + "\n"
    m = re.search(r"^## Notes for reviewers[^\n]*\n", s, re.M)
    if m:                                                        # first in the reviewers' notes
        s = s[:m.end()] + "\n" + bullet + s[m.end():]
    else:
        f = s.find("🤖 Generated with")
        s = (s[:f] + bullet + "\n" + s[f:]) if f >= 0 else (s.rstrip("\n") + "\n\n" + bullet)
open(p, "w").write(s)
PY
    ;;
  check)
    BODY="${2:-}" HEAD="${3:-}"; [ -f "$BODY" ] && [ -n "$HEAD" ] || die "check needs a body file and the PR's head sha"
    R="$(grep -o "$OPEN.*$CLOSE" "$BODY" | head -1 || true)"
    [ -n "$R" ] || { echo "RECEIPT none"; exit 0; }
    S="$(printf '%s' "$R" | sed -nE 's/.*\*\*Review:\*\* `([0-9a-f]{7,40})`.*/\1/p')"
    case "$HEAD" in "$S"*) [ -n "$S" ] && { echo "RECEIPT ok $S"; exit 0; } ;; esac
    echo "RECEIPT mismatch ${S:-?}"
    ;;
  *) die "usage: review-receipt.sh line <doc> | apply <body> <line> | check <body> <head-sha>" ;;
esac
