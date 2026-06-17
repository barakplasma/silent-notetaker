#!/usr/bin/env bash
# Deploy the Silent Notetaker to Cloudflare Pages.
#
# Cloudflare Pages serves the small static files with cross-origin-isolation
# headers (see _headers). Large model weights (titanet.onnx ~40 MB, Nemotron
# encoder ~881 MB) are NOT deployed here — they live on HuggingFace CDN
# (Pages has a 25 MB per-file limit), loaded at runtime.
#
# Both wasm-pack crates are built at deploy time (NOT committed to git):
#   - crates/nemotron-asr  → dist/crates/nemotron-asr/pkg/
#   - crates/silent-web    → dist/crates/silent-web/pkg/
#
# Free tier: unlimited bandwidth, so heavy usage stays $0.
#
# One-time setup:
#   npm install -g wrangler   # or: brew install cloudflare-wrangler2
#   wrangler login            # opens browser, authorizes your Cloudflare account
#
# Usage:
#   ./deploy-cloudflare.sh              # build + deploy
#   ./deploy-cloudflare.sh --dry-run    # build + gate check, stop before deploy
#
set -euo pipefail
cd "$(dirname "$0")"

DRY_RUN=false
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=true ;;
    *) echo "Unknown argument: $arg"; exit 1 ;;
  esac
done

PROJECT="${CF_PAGES_PROJECT:-silent-notetaker}"
DIST="dist"

# ── 1 + 2. Build wasm + assemble dist/ ────────────────────────────────────────
#
# scripts/assemble-dist.sh is the shared assembly step used by BOTH this script
# and Containerfile (self-hosted Caddy image), preventing the file-list from
# drifting between the two deploy paths.

./scripts/assemble-dist.sh

# ── 3. Deploy gate (R6) ───────────────────────────────────────────────────────

echo "▸ Running xtask deploy-gate ..."
cargo run -p xtask -- deploy-gate "$DIST"
echo "✓ deploy-gate PASS"

# ── 4. Deploy to Cloudflare Pages ─────────────────────────────────────────────

if [ "$DRY_RUN" = true ]; then
  echo "▸ --dry-run: skipping wrangler deploy. Bundle is ready in ./$DIST"
  exit 0
fi

echo "▸ Deploying to Cloudflare Pages project '$PROJECT' ..."
# Cloudflare environment tokens lack Pages permissions; unset them so wrangler
# falls back to the wrangler login OAuth token.
unset CLOUDFLARE_API_TOKEN CF_API_TOKEN
wrangler pages deploy "$DIST" --project-name "$PROJECT" --commit-dirty=true

echo "✓ Done. Cross-origin isolation is set via _headers (COOP/COEP)."
