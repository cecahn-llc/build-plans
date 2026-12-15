#!/usr/bin/env bash
# Upload files to a repo's Cloudflare R2 bucket and print their public URLs.
#
#   scripts/lib/r2-upload.sh --workdir DIR --prefix KEY_PREFIX FILE...
#   scripts/lib/r2-upload.sh --workdir DIR --check
#
# Prints one line per uploaded file:  <file>\t<public-url>
# --check prints "r2=configured" / "r2=missing:<VARS>" and exits without uploading.
#
# Exit codes:  0 ok · 2 usage · 3 R2 not configured · 4 no working upload path
#              5 uploaded but the public URL isn't fetchable (bucket isn't public)
#
# Config is PER-REPO, read from $WORKDIR/.env.local first, then $WORKDIR/.env:
#   R2_ENDPOINT R2_BUCKET R2_PUBLIC_BASE_URL R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY
#
# The vars are EXTRACTED, never sourced. An env file is not guaranteed to be
# shell-safe — one repo's .env.local opened with an unquoted Postgres URL whose bare
# `&` makes `. .env.local` die under zsh, and `set -a` then leaves every var empty,
# which reads as "R2 not configured" and silently degrades a working setup.
#
# Used by /browser-test (uploads each screenshot as it's captured, so the evidence
# doc carries public URLs) and by /bp:pr (fallback, for images no browser-test produced).
set -euo pipefail

WORKDIR="$PWD"; PREFIX=""; CHECK=0; FILES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --workdir) WORKDIR="${2:-}"; shift 2 ;;
    --prefix)  PREFIX="${2:-}"; PREFIX="${PREFIX%/}"; shift 2 ;;
    --check)   CHECK=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    -*)        echo "r2-upload.sh: unknown flag $1" >&2; exit 2 ;;
    *)         FILES+=("$1"); shift ;;
  esac
done
[ -d "$WORKDIR" ] || { echo "r2-upload.sh: no such workdir: $WORKDIR" >&2; exit 2; }

# --- config -----------------------------------------------------------------
r2get() {  # first hit wins: .env.local overrides .env
  local f v
  for f in "$WORKDIR/.env.local" "$WORKDIR/.env"; do
    [ -f "$f" ] || continue
    v="$(grep -m1 "^[[:space:]]*$1=" "$f" 2>/dev/null | cut -d= -f2- \
         | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
               -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'\$//")" || true
    [ -n "$v" ] && { printf '%s' "$v"; return 0; }
  done
}
R2_ENDPOINT="$(r2get R2_ENDPOINT)";               R2_BUCKET="$(r2get R2_BUCKET)"
R2_PUBLIC_BASE_URL="$(r2get R2_PUBLIC_BASE_URL)"; R2_ACCESS_KEY_ID="$(r2get R2_ACCESS_KEY_ID)"
R2_SECRET_ACCESS_KEY="$(r2get R2_SECRET_ACCESS_KEY)"
R2_PUBLIC_BASE_URL="${R2_PUBLIC_BASE_URL%/}"

MISSING=""
for v in R2_ENDPOINT R2_BUCKET R2_PUBLIC_BASE_URL R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY; do
  eval "[ -n \"\${$v:-}\" ]" || MISSING="$MISSING${MISSING:+,}$v"
done

if [ "$CHECK" = 1 ]; then
  [ -z "$MISSING" ] && { echo "r2=configured bucket=$R2_BUCKET base=$R2_PUBLIC_BASE_URL"; exit 0; }
  echo "r2=missing:$MISSING"; exit 3
fi
[ -z "$MISSING" ] || { echo "r2-upload.sh: not configured in $WORKDIR/.env.local or .env (missing: $MISSING)" >&2; exit 3; }
[ ${#FILES[@]} -gt 0 ] || { echo "r2-upload.sh: no files given" >&2; exit 2; }

ctype() {
  case "${1##*.}" in
    png) echo image/png ;; jpg|jpeg) echo image/jpeg ;; webp) echo image/webp ;;
    gif) echo image/gif ;; svg) echo image/svg+xml ;; mp4) echo video/mp4 ;;
    # An index/gallery page uploaded alongside its images must render, not download —
    # octet-stream makes the browser save the file instead of showing it.
    html|htm) echo text/html ;;
    *)   echo application/octet-stream ;;
  esac
}
key_for() { printf '%s%s' "${PREFIX:+$PREFIX/}" "$(basename "$1")"; }

# --- pick an upload path ----------------------------------------------------
# The S3 keys are what R2 actually wants. Don't gate on the `aws` CLI — it usually
# isn't installed, and gating on it throws away a perfectly good config.
HAVE_SDK=0
if command -v node >/dev/null 2>&1 &&
   (cd "$WORKDIR" && node -e "require.resolve('@aws-sdk/client-s3')" >/dev/null 2>&1); then
  HAVE_SDK=1
fi

upload_sdk() {  # a throwaway .mjs INSIDE $WORKDIR so its node_modules resolves
  local script="$WORKDIR/.r2-upload-$$.mjs"
  trap 'rm -f "$script"' RETURN
  cat > "$script" <<'MJS'
import { readFile } from 'node:fs/promises'
import { S3Client, PutObjectCommand } from '@aws-sdk/client-s3'
const [, , bucket, ...pairs] = process.argv
const s3 = new S3Client({
  region: 'auto',
  endpoint: process.env.R2_ENDPOINT,
  credentials: { accessKeyId: process.env.R2_ACCESS_KEY_ID, secretAccessKey: process.env.R2_SECRET_ACCESS_KEY },
})
for (let i = 0; i < pairs.length; i += 3) {
  const [file, key, type] = pairs.slice(i, i + 3)
  await s3.send(new PutObjectCommand({
    Bucket: bucket, Key: key, Body: await readFile(file), ContentType: type,
  }))
  process.stdout.write(`ok\t${file}\t${key}\n`)
}
MJS
  local args=() f
  for f in "${FILES[@]}"; do args+=("$f" "$(key_for "$f")" "$(ctype "$f")"); done
  R2_ENDPOINT="$R2_ENDPOINT" R2_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID" \
  R2_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY" \
    node "$script" "$R2_BUCKET" "${args[@]}"
}

upload_awscli() {
  local f k
  for f in "${FILES[@]}"; do
    k="$(key_for "$f")"
    AWS_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY" \
    AWS_DEFAULT_REGION=auto AWS_REQUEST_CHECKSUM_CALCULATION=when_required \
      aws s3 cp "$f" "s3://$R2_BUCKET/$k" --endpoint-url "$R2_ENDPOINT" \
        --content-type "$(ctype "$f")" >/dev/null || return 1
    printf 'ok\t%s\t%s\n' "$f" "$k"
  done
}

upload_wrangler() {
  # Last resort: wrangler authenticates with CLOUDFLARE_API_TOKEN, NOT the R2 S3 keys,
  # so it 403s "Authentication error" whenever that token lacks R2 write. That is a
  # different credential path failing — never read it as "R2 is misconfigured".
  local f k
  for f in "${FILES[@]}"; do
    k="$(key_for "$f")"
    npx --yes wrangler r2 object put "$R2_BUCKET/$k" --file "$f" \
      --content-type "$(ctype "$f")" --remote >/dev/null 2>&1 || return 1
    printf 'ok\t%s\t%s\n' "$f" "$k"
  done
}

# Discard a partial result on failure and fall through to the next path — half an upload
# reported as success is worse than trying the next mechanism (PUT is idempotent, so
# re-uploading the shots an earlier path already managed costs nothing).
RESULT=""
if [ "$HAVE_SDK" = 1 ]; then RESULT="$(upload_sdk)" || RESULT=""; fi
if [ -z "$RESULT" ] && command -v aws >/dev/null 2>&1; then RESULT="$(upload_awscli)" || RESULT=""; fi
if [ -z "$RESULT" ] && command -v npx >/dev/null 2>&1; then RESULT="$(upload_wrangler)" || RESULT=""; fi
[ -n "$RESULT" ] || { echo "r2-upload.sh: no working upload path (@aws-sdk/client-s3, aws, wrangler all failed)" >&2; exit 4; }

# --- verify, then print -----------------------------------------------------
# A key that uploaded is not necessarily a key GitHub's Camo proxy can fetch. If the
# bucket has no public access (r2.dev disabled, no custom domain) the embeds render as
# broken images — better to say so than to post a PR body full of dead pictures.
RC=0
while IFS=$'\t' read -r _ok file key; do
  [ -n "${key:-}" ] || continue
  url="$R2_PUBLIC_BASE_URL/$key"
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$url" || echo 000)"
  if [ "$code" = 200 ]; then printf '%s\t%s\n' "$file" "$url"
  else echo "r2-upload.sh: $url returned HTTP $code — bucket is not publicly fetchable" >&2; RC=5
  fi
done <<< "$RESULT"
exit $RC
