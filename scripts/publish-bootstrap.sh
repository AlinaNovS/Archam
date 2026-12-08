#!/usr/bin/env bash
#
# Publishes the files a self-hosted install bootstraps from to the CDN bucket.
#
# Why this exists: install.sh and upgrade.sh fetch their companions over plain
# HTTPS with no credentials, and the repository they used to come from is
# private -- raw.githubusercontent.com answers 404 to a stranger -- while the
# forge answers 303 to the login page for every path, because
# REQUIRE_SIGNIN_VIEW is the one gate keeping it off the internet. Neither can
# serve an installer. The CDN bucket can: it is already world-readable, and
# fetch-assets.sh already pulls the game's images from it during the same
# install.
#
# install.sh and upgrade.sh also go to the bucket ROOT, so the documented
# one-liner is short enough to type.
#
# Usage:
#   scripts/publish-bootstrap.sh                      # from the working tree
#   scripts/publish-bootstrap.sh <git-ref>            # from committed contents
#   scripts/publish-bootstrap.sh --releases <dir> <version>
#
# Environment:
#   ASSET_BUCKET       bucket to upload to (default: arkham-horror-assets)
#   BOOTSTRAP_PREFIX   key prefix for the fetched set (default: bootstrap/main)
#   DRY_RUN            set to 1 to print what would upload and exit
#
set -euo pipefail

BUCKET="${ASSET_BUCKET:-arkham-horror-assets}"
PREFIX="${BOOTSTRAP_PREFIX:-bootstrap/main}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

info() { printf '\033[0;32m==> %s\033[0m\n' "$*"; }
die()  { printf '\033[0;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

command -v aws >/dev/null 2>&1 || die "the aws CLI is not installed"

# Text, every one of them: a browser should show an installer rather than
# download it, and curl does not care either way.
TYPE="text/plain; charset=utf-8"
# Short, deliberately. These keys are mutable -- an installer is republished in
# place -- so a long TTL would hand out yesterday's install.sh for a week.
CACHE="public, max-age=300"

# ── Releases ──────────────────────────────────────────────────────────────────

if [ "${1:-}" = "--releases" ]; then
  dir="${2:?usage: publish-bootstrap.sh --releases <dir> <version>}"
  version="${3:?usage: publish-bootstrap.sh --releases <dir> <version>}"
  [ -d "$dir" ] || die "no such directory: $dir"

  shopt -s nullglob
  archives=("$dir"/*.tar.gz)
  [ ${#archives[@]} -gt 0 ] || die "no .tar.gz archives in $dir"

  for archive in "${archives[@]}"; do
    base="$(basename "$archive")"
    # The version is in the file name from the workflow's repack step; strip it
    # for the `latest` copy, so the documented link never carries a version.
    unversioned="${base/-$version/}"
    for key in "releases/$version/$base" "releases/latest/$unversioned"; do
      info "$base -> s3://$BUCKET/$key"
      [ "${DRY_RUN:-0}" = "1" ] && continue
      aws s3 cp "$archive" "s3://$BUCKET/$key" --acl public-read \
        --cache-control "public, max-age=300" --content-type "application/gzip"
    done
  done
  exit 0
fi

# ── The bootstrap set ─────────────────────────────────────────────────────────

src="$ROOT_DIR"
if [ -n "${1:-}" ]; then
  # git archive sees only committed files, which is the point: publish what is
  # in the ref, not whatever is lying around the working tree.
  src="$(mktemp -d)"
  trap 'rm -rf "$src"' EXIT
  info "Extracting $1"
  git -C "$ROOT_DIR" archive "$1" | tar -x -C "$src"
fi

[ -f "$src/migrations/sqitch.plan" ] || die "no migrations/sqitch.plan in $src"

migrations=()
while read -r m; do
  [ -n "$m" ] && migrations+=("migrations/deploy/$m.sql")
done < <(grep -vE '^[[:space:]]*(%|#|$)' "$src/migrations/sqitch.plan" | awk '{print $1}')

files=(
  docker-compose.yml
  setup.sql
  scripts/fetch-assets.sh
  upgrade.sh
  migrate.sh
  migrations/sqitch.plan
  "${migrations[@]}"
)

# ── The guard ─────────────────────────────────────────────────────────────────
#
# Every path install.sh or upgrade.sh fetches has to be in the set above. They
# fetch with no credentials from a bucket nobody is watching, so a path added
# there and forgotten here does not fail loudly -- it 404s on a stranger's
# machine, halfway through an install, and we never hear about it.
missing=()
while read -r ref; do
  [ -z "$ref" ] && continue
  # The migration loop fetches "$REPO_RAW/migrations/deploy/$m.sql"; the plan
  # above is what expands it, so the literal stands for all of them.
  [ "$ref" = 'migrations/deploy/$m.sql' ] && continue
  printf '%s\n' "${files[@]}" | grep -qxF "$ref" || missing+=("$ref")
done < <(grep -ohE '\$REPO_RAW/[^"'"'"' ]+' "$src/install.sh" "$src/upgrade.sh" | sed 's|\$REPO_RAW/||' | sort -u)

if [ ${#missing[@]} -gt 0 ]; then
  printf '!! fetched by install.sh/upgrade.sh but not published:\n' >&2
  printf '   %s\n' "${missing[@]}" >&2
  die "add them to \$files in $(basename "$0")"
fi

for f in "${files[@]}"; do
  [ -f "$src/$f" ] || die "missing: $f"
done

info "Publishing ${#files[@]} files to s3://$BUCKET/$PREFIX/"
for f in "${files[@]}"; do
  [ "${DRY_RUN:-0}" = "1" ] && { printf '   %s\n' "$f"; continue; }
  aws s3 cp "$src/$f" "s3://$BUCKET/$PREFIX/$f" --acl public-read \
    --cache-control "$CACHE" --content-type "$TYPE" --only-show-errors
done

# The entry points, where the one-liner points.
for f in install.sh upgrade.sh; do
  info "$f -> s3://$BUCKET/$f"
  [ "${DRY_RUN:-0}" = "1" ] && continue
  aws s3 cp "$src/$f" "s3://$BUCKET/$f" --acl public-read \
    --cache-control "$CACHE" --content-type "$TYPE" --only-show-errors
done

info "Done. Verify with: curl -fsSL https://assets.arkhamhorror.app/install.sh | head -20"
