#!/usr/bin/env bash
#
# The whole production deploy: preflight checks, build + rollout, push.
#
# Replaces the hand-run pair
#
#   make v2-deploy-committed-multiarch && git push
#
# which is correct but silent about the steps that are NOT part of it. The
# rollout publishes the frontend bundles and the installer bootstrap set itself
# (see V2_PUBLISH_ASSETS / V2_PUBLISH_BOOTSTRAP in the Makefile), but nothing in
# it syncs card art to the CDN, regenerates the image manifests, regenerates
# setup.sql, or applies a migration to the production database. Each of those
# fails quietly and late: art 404s, a fresh install gets a schema older than the
# code, a new column is missing from the one database that matters.
#
# So every check here answers one question -- "is there a deploy step this build
# needs that the build will not do?" -- and the fixable ones are run before the
# build rather than reported for later.
#
# Usage:
#   scripts/deploy.sh                 # check, fix, build, roll out, push
#   scripts/deploy.sh --dry-run       # run every check, then stop
#   scripts/deploy.sh --no-fix        # report findings instead of fixing them
#   scripts/deploy.sh --no-push       # deploy, but leave the push to you
#   scripts/deploy.sh --check-assets  # also compare the image tree against S3
#   scripts/deploy.sh --migrations-applied   # you have applied them to prod by hand
#   scripts/deploy.sh --force         # carry on past a blocking finding
#   scripts/deploy.sh --ref <ref>     # deploy a ref other than HEAD (implies --no-fix)
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

# ── options ───────────────────────────────────────────────────────────────────
REF="HEAD"
REF_EXPLICIT=0
DO_FIX=1
DO_PUSH=1
# Off by default: image sync to the CDN is handled by hand, and the check costs
# about four minutes (~90s of it watermark-cards walking 34k cards, then four
# bucket listings). --check-assets asks for it; `make sync-images-check` is the
# same question on its own.
DO_ASSETS=0
DRY_RUN=0
FORCE=0
MIGRATIONS_APPLIED=0
DEPLOY_TARGET="${DEPLOY_TARGET:-v2-deploy-committed-multiarch}"
# Where the deployed commit is recorded, so the next deploy can tell which
# migrations production has already seen. Metadata on the Deployment, not on its
# pod template, so writing it rolls nothing.
SHA_ANNOTATION="arkham.app/deployed-sha"

while [ $# -gt 0 ]; do
  case "$1" in
    --ref|-r)      REF="${2:?--ref needs a git ref}"; REF_EXPLICIT=1; shift 2 ;;
    --no-fix)      DO_FIX=0; shift ;;
    --no-push)     DO_PUSH=0; shift ;;
    --check-assets) DO_ASSETS=1; shift ;;
    --skip-assets) DO_ASSETS=0; shift ;;  # the default; accepted so it is not an error
    --dry-run)     DRY_RUN=1; shift ;;
    --force)       FORCE=1; shift ;;
    --migrations-applied) MIGRATIONS_APPLIED=1; shift ;;
    --target)      DEPLOY_TARGET="${2:?--target needs a make target}"; shift 2 ;;
    -h|--help)     sed -n '2,30p' "$0" | sed 's/^#\{1,2\} \{0,1\}//'; exit 0 ;;
    *)             echo "unknown option: $1 (try --help)" >&2; exit 2 ;;
  esac
done

# A ref other than HEAD must not be "fixed": every fix commits to the current
# branch, which would not be in the ref being built anyway.
if [ "$REF_EXPLICIT" = 1 ]; then DO_FIX=0; fi

# ── output ────────────────────────────────────────────────────────────────────
if [ -t 1 ]; then
  RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[0;33m'
  BLUE=$'\033[0;34m'; BOLD=$'\033[1m'; RESET=$'\033[0m'
else
  RED=; GREEN=; YELLOW=; BLUE=; BOLD=; RESET=
fi

step()  { printf '\n%s══ %s%s\n' "$BOLD$BLUE" "$*" "$RESET"; }
ok()    { printf '   %s✓%s %s\n' "$GREEN" "$RESET" "$*"; }
warn()  { printf '   %s!%s %s\n' "$YELLOW" "$RESET" "$*"; }
fail()  { printf '   %s✗%s %s\n' "$RED" "$RESET" "$*"; }
die()   { printf '\n%sdeploy aborted:%s %s\n' "$BOLD$RED" "$RESET" "$*" >&2; exit 1; }

# Findings that this script cannot fix for you. Collected rather than fatal on
# the spot, so one run tells you everything that is wrong.
BLOCKERS=()
block() { fail "$1"; BLOCKERS+=("$1"); }

# ── 1. tooling ────────────────────────────────────────────────────────────────
# All of it checked up front. The asset upload and the rollout happen at the END
# of a build that takes 10-60 minutes, so an expired credential found there
# costs the whole build; found here it costs nothing.
step "Checking tooling"

for tool in git docker node aws kubectl; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool is not installed"
done
ok "git, docker, node, aws, kubectl present"

docker info >/dev/null 2>&1 || die "the docker daemon is not running"
ok "docker daemon is up"

if ! AWS_WHO="$(aws sts get-caller-identity --query Arn --output text 2>&1)"; then
  die "aws credentials are not usable -- the CDN upload at the end of the build would fail:
    $AWS_WHO"
fi
ok "aws credentials valid ($AWS_WHO)"

# ── 2. git state ──────────────────────────────────────────────────────────────
step "Checking git state"

TAG="$(git rev-parse --short "$REF" 2>/dev/null)" || die "cannot resolve ref '$REF'"
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
ok "deploying $REF = $TAG"

if [ "$BRANCH" != "main" ]; then
  warn "on branch '$BRANCH', not main"
fi

# The deploy builds from `git archive <ref>`, so uncommitted work is simply not
# in the image. Worth saying out loud, because the image tag carries no -dirty
# marker on this path and the result looks like a successful deploy of work that
# never shipped.
if [ -n "$(git status --porcelain)" ]; then
  warn "working tree is dirty; this build uses committed contents only"
  git status --porcelain | sed 's/^/       /' | head -10
fi

# Two remotes matter here and they are not the same one. The branch tracks
# origin/main, but remote.pushdefault is `forge`, so the bare `git push` that
# ends this script goes to the forge and the forge's push mirror forwards it to
# GitHub. Being behind EITHER is a reason to stop: behind the push remote the
# push is rejected, and behind the fetch remote this deploy ships a tree that is
# about to be reordered under it. (@{push} is no help -- git refuses to name a
# single destination for push.default=simple when the pushremote differs.)
PUSH_REMOTE="$(git config --get "branch.$BRANCH.pushremote" \
  || git config --get remote.pushdefault \
  || git config --get "branch.$BRANCH.remote" || true)"
FETCH_REMOTE="$(git config --get "branch.$BRANCH.remote" || true)"

CHECKED=""
for REMOTE in $PUSH_REMOTE $FETCH_REMOTE; do
  case " $CHECKED " in *" $REMOTE "*) continue ;; esac
  CHECKED="$CHECKED $REMOTE"

  if ! git fetch --quiet "$REMOTE" 2>/dev/null; then
    warn "could not fetch $REMOTE; skipping its behind-check"
    continue
  fi
  TRACK="$REMOTE/$BRANCH"
  if ! git rev-parse --verify --quiet "$TRACK" >/dev/null; then
    warn "$TRACK does not exist yet; skipping its behind-check"
    continue
  fi

  BEHIND="$(git rev-list --count "$REF..$TRACK")"
  AHEAD="$(git rev-list --count "$TRACK..$REF")"
  if [ "$BEHIND" != "0" ]; then
    block "$TRACK has $BEHIND commit(s) you do not have; pull before deploying."
  else
    ok "in step with $TRACK ($AHEAD to push)"
  fi
done

if [ -z "$CHECKED" ]; then
  warn "no remote configured for '$BRANCH'; skipping the behind-upstream checks"
fi

# ── 3. what production already has ────────────────────────────────────────────
# Needed for the migration check below. Reading the cluster is fine; reading the
# production DATABASE is not, so the deployed commit is the only thing asked for
# and the migration question is answered from git.
step "Checking what production is running"

# Asked of make rather than repeated here, so renaming the namespace, the
# deployment or the kubeconfig path in the Makefile does not quietly leave this
# script annotating something that no longer exists.
mk_var() { make --no-print-directory "print-$1"; }
K8S_NAMESPACE="$(mk_var V2_NAMESPACE)"
K8S_DEPLOYMENT="$(mk_var V2_DEPLOYMENT)"
export KUBECONFIG="$(mk_var V2_KUBECONFIG)"
DEPLOYED_SHA=""
if make --no-print-directory v2-kubeconfig-ensure >/dev/null 2>&1; then
  DEPLOYED_SHA="$(kubectl -n "$K8S_NAMESPACE" get deployment "$K8S_DEPLOYMENT" \
    -o "jsonpath={.metadata.annotations.${SHA_ANNOTATION//./\\.}}" \
    --request-timeout=10s 2>/dev/null || true)"
fi

if [ -n "$DEPLOYED_SHA" ]; then
  ok "production is on $DEPLOYED_SHA"
elif [ -z "${KUBECONFIG:-}" ] || [ ! -f "$KUBECONFIG" ]; then
  warn "no kubeconfig; cannot tell what production is running"
else
  warn "production carries no $SHA_ANNOTATION annotation yet (set by this script after a successful deploy)"
fi

# ── 4. migrations production has not seen ─────────────────────────────────────
# The k8s rollout applies NO migrations: there is no init container and
# web-entrypoint.sh only assembles DATABASE_URL. Only docker-compose has a
# migrate service. So in production a migration is applied by hand, and it must
# be applied BEFORE code that expects the column is serving traffic.
step "Checking for migrations production has not seen"

if [ -z "$DEPLOYED_SHA" ]; then
  warn "deployed commit unknown; cannot diff migrations. Confirm by hand that production's schema matches migrations/sqitch.plan"
elif ! git cat-file -e "$DEPLOYED_SHA^{commit}" 2>/dev/null; then
  warn "deployed commit $DEPLOYED_SHA is not in this repository; cannot diff migrations"
else
  PENDING="$(git diff --name-only "$DEPLOYED_SHA" "$REF" \
    -- migrations/sqitch.plan migrations/deploy/ 2>/dev/null || true)"
  if [ -n "$PENDING" ]; then
    fail "migrations changed since $DEPLOYED_SHA:"
    echo "$PENDING" | sed 's/^/       /'
    # Deliberately not auto-fixable: applying it needs the production database,
    # and that is the one thing this script must never reach into.
    if [ "$MIGRATIONS_APPLIED" = 1 ]; then
      warn "--migrations-applied: taking your word that production already has these"
    else
      block "production's database needs these applied BY HAND -- before this code serves traffic, not after. Nothing in the k8s rollout applies them. Re-run with --migrations-applied once they are in."
    fi
  else
    ok "no migration changes since $DEPLOYED_SHA"
  fi
fi

# ── 5. setup.sql ──────────────────────────────────────────────────────────────
# Generated from migrations/, and the schema every fresh install starts from:
# the offline package, a new Docker install, a new checkout. Shipping it stale
# is what broke registration for offline users once already.
step "Checking setup.sql against migrations/"

SETUP_STALE=0
if scripts/gen-setup-sql.sh --check >/dev/null 2>&1; then
  ok "setup.sql matches migrations/"
else
  SETUP_STALE=1
  fail "setup.sql does not match migrations/"
fi

# ── 6. image manifests ────────────────────────────────────────────────────────
step "Checking image manifests"

MANIFEST_STALE=0
# It reports the drift itself; captured rather than piped so the indented output
# cannot race ahead of the next check's heading.
MANIFEST_REPORT=""
if MANIFEST_REPORT="$(node scripts/generate-manifest.cjs --check 2>&1)"; then
  ok "image manifests are up to date"
else
  MANIFEST_STALE=1
  printf '%s\n' "$MANIFEST_REPORT" | sed 's/^/   /'
fi

# ── 7. images on the CDN ──────────────────────────────────────────────────────
# Asked by running the real syncs with --dryrun, so the card split and the
# exclude rules have exactly one definition (the Makefile's) rather than a
# second, drifting copy here.
step "Checking images on the CDN"

ASSETS_STALE=0
if [ "$DO_ASSETS" = 0 ]; then
  # Deliberate, so stated plainly rather than flagged. Note what rides on it:
  # with no S3 comparison the manifest fix below can commit a manifest naming an
  # image the CDN has not got, and `make fetch-images` would 404 on that name.
  printf '   not checked -- image sync is handled by hand (--check-assets to check)\n'
else
  PENDING_UPLOADS="$(mktemp)"
  trap 'rm -f "$PENDING_UPLOADS"' EXIT
  # Measured at about four minutes: ~90s of it is watermark-cards walking 34k
  # cards to confirm the rendition tree is current, then four bucket listings.
  # Long, but it is 7% of a warm build and it is the only check that sees card
  # art and card-data JSON, neither of which the rollout touches.
  printf '   comparing the image tree against s3 (a few minutes; --skip-assets to skip)...\n'
  if ! make --no-print-directory sync-images-check >"$PENDING_UPLOADS" 2>/dev/null; then
    warn "the dryrun itself failed; run 'make sync-images-check' to see why"
  fi
  UPLOAD_COUNT="$(grep -c '^(dryrun)' "$PENDING_UPLOADS" 2>/dev/null || true)"
  UPLOAD_COUNT="${UPLOAD_COUNT:-0}"
  if [ "$UPLOAD_COUNT" -gt 0 ]; then
    ASSETS_STALE=1
    fail "$UPLOAD_COUNT file(s) are not on the CDN:"
    grep '^(dryrun)' "$PENDING_UPLOADS" | head -10 | sed 's/^/       /'
    [ "$UPLOAD_COUNT" -gt 10 ] && printf '       ... and %s more\n' "$((UPLOAD_COUNT - 10))"
  else
    ok "every image is on the CDN"
  fi
fi

# ── 8. fix what can be fixed ──────────────────────────────────────────────────
step "Outstanding deploy steps"

NEEDS_WORK=$(( SETUP_STALE + MANIFEST_STALE + ASSETS_STALE ))

if [ "$NEEDS_WORK" = 0 ]; then
  ok "nothing outstanding"
elif [ "$DO_FIX" = 0 ]; then
  [ "$SETUP_STALE"    = 1 ] && warn "setup.sql stale        -> make setup-sql"
  [ "$MANIFEST_STALE" = 1 ] && warn "manifests stale        -> make generate-manifest"
  [ "$ASSETS_STALE"   = 1 ] && warn "images not on the CDN  -> make sync-and-manifest"
  if [ "$REF_EXPLICIT" = 1 ]; then
    block "the findings above need fixing on the branch, and --ref builds '$REF'; deploy HEAD instead, or fix and commit by hand"
  else
    block "run the commands above, commit the result, and deploy again (or drop --no-fix)"
  fi
else
  # Order matters: the sync uploads the art, THEN the manifests are regenerated
  # so they describe what is actually fetchable. sync-and-manifest does both.
  if [ "$ASSETS_STALE" = 1 ]; then
    printf '   %s>%s make sync-and-manifest\n' "$BOLD" "$RESET"
    make --no-print-directory sync-and-manifest || die "sync-and-manifest failed"
    MANIFEST_STALE=0
  elif [ "$MANIFEST_STALE" = 1 ]; then
    printf '   %s>%s make generate-manifest\n' "$BOLD" "$RESET"
    make --no-print-directory generate-manifest || die "generate-manifest failed"
  fi

  if [ "$SETUP_STALE" = 1 ]; then
    printf '   %s>%s make setup-sql\n' "$BOLD" "$RESET"
    make --no-print-directory setup-sql || die "setup-sql failed"
  fi

  # The build reads committed contents, so a fix left in the working tree would
  # not reach the image -- which is the very bug these checks exist to catch.
  # Committing is therefore part of the fix, not a convenience.
  FIXED_FILES="$(git status --porcelain -- setup.sql frontend/image-manifest.json \
    frontend-3ed/image-manifest.json | awk '{print $2}')"
  if [ -n "$FIXED_FILES" ]; then
    printf '   %s>%s committing the regenerated files\n' "$BOLD" "$RESET"
    # shellcheck disable=SC2086
    git add $FIXED_FILES
    git commit --quiet -m "Regenerate deploy artifacts before deploy

$(echo "$FIXED_FILES" | sed 's/^/- /')" || die "could not commit the regenerated files"
    TAG="$(git rev-parse --short HEAD)"
    REF="HEAD"
    ok "committed as $TAG"
  else
    ok "fixes needed no committed change"
  fi
fi

# ── 9. verdict ────────────────────────────────────────────────────────────────
if [ "${#BLOCKERS[@]}" -gt 0 ]; then
  printf '\n%s%s blocking finding(s):%s\n' "$BOLD$RED" "${#BLOCKERS[@]}" "$RESET"
  for b in "${BLOCKERS[@]}"; do printf '  %s•%s %s\n' "$RED" "$RESET" "$b"; done
  if [ "$FORCE" = 0 ]; then
    die "fix the above, or re-run with --force to deploy anyway"
  fi
  warn "--force: deploying past the findings above"
fi

if [ "$DRY_RUN" = 1 ]; then
  printf '\n%s--dry-run: stopping before the build.%s Would run:\n' "$BOLD" "$RESET"
  printf '  make %s V2_GIT_REF=%s\n' "$DEPLOY_TARGET" "$REF"
  [ "$DO_PUSH" = 1 ] && printf '  git push\n'
  exit 0
fi

# ── 10. build and roll out ────────────────────────────────────────────────────
step "Building and rolling out ($DEPLOY_TARGET)"
printf '   this is the long part: 10 minutes warm, up to an hour cold\n'

make "$DEPLOY_TARGET" V2_GIT_REF="$REF" || die "the build/rollout failed"

# ── 11. record what production is now running ─────────────────────────────────
step "Recording the deployed commit"

DEPLOYED_NOW="$(git rev-parse --short "$REF")"
if kubectl -n "$K8S_NAMESPACE" annotate --overwrite deployment "$K8S_DEPLOYMENT" \
     "$SHA_ANNOTATION=$DEPLOYED_NOW" --request-timeout=10s >/dev/null 2>&1; then
  ok "annotated $K8S_DEPLOYMENT with $SHA_ANNOTATION=$DEPLOYED_NOW"
else
  warn "could not annotate the deployment; the next deploy will not be able to diff migrations"
fi

# ── 12. push ──────────────────────────────────────────────────────────────────
if [ "$DO_PUSH" = 1 ]; then
  step "Pushing"
  git push || die "the deploy succeeded but the push failed; push by hand"
  ok "pushed"
else
  warn "--no-push: $DEPLOYED_NOW is deployed but not pushed"
fi

printf '\n%s✓ deployed %s%s\n' "$BOLD$GREEN" "$DEPLOYED_NOW" "$RESET"
