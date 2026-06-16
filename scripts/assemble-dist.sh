#!/usr/bin/env bash
# scripts/assemble-dist.sh — Build wasm + assemble dist/ + write wasm-hashes.txt.
#
# Shared assembly step called by BOTH deploy-cloudflare.sh (Cloudflare Pages) and
# Containerfile (self-hosted Caddy image). Keeping the file-list here prevents the
# two deploy paths from drifting out of sync.
#
# Usage (from repo root):
#   ./scripts/assemble-dist.sh [--dist <path>]
#   DIST=out ./scripts/assemble-dist.sh
#
# Environment:
#   DIST   Output directory (default: dist)
set -euo pipefail
cd "$(dirname "$0")/.."

DIST="${DIST:-dist}"

# ── 1. Build wasm (reproducible — PRD R8) ──────────────────────────────────────
echo "▸ Building wasm (reproducible, scripts/build-wasm.sh) ..."
WASM_MANIFEST="$(./scripts/build-wasm.sh | tail -2)"

# ── 2. Assemble dist/ ──────────────────────────────────────────────────────────
echo "▸ Assembling deploy bundle in ./$DIST ..."
rm -rf "$DIST"
mkdir -p "$DIST"

# App shell + worker
cp index.html "$DIST/"
cp question-worker.js "$DIST/"
cp nemotron-engine.js "$DIST/"
cp diarization-engine.js "$DIST/"
cp notes-engine.js "$DIST/"
cp session-engine.js "$DIST/"
cp storage-engine.js "$DIST/"
cp exports-engine.js "$DIST/"
cp bridge-engine.js "$DIST/"
cp selection-engine.js "$DIST/"
# Phase 5 (step y2-engine-paths; Appendix A rows 10, 11): the js-host engine
# loaders that drive the silent_web `WasmWhisperStream`/`WasmVoxtralRecycle`/
# `WasmSenseVoice`/`WasmDual` policies (REPLACED the inline index.html loops).
cp whisper-engine.js "$DIST/"
cp voxtral-engine.js "$DIST/"
cp sensevoice-engine.js "$DIST/"
cp dual-engine.js "$DIST/"
# Phase 5 (step y3-diag-wiring; Appendix A rows 34, 35): the crash-diagnostics +
# PerfMonitor loader that drives the silent_web `WasmDiag` sampler.
cp diag-engine.js "$DIST/"
# Phase 6 (Task J2 / R7): the sandboxed-iframe extension host runtime.
cp extension-host.js "$DIST/"
mkdir -p "$DIST/extensions"
cp -r extensions/reference-notes-export "$DIST/extensions/reference-notes-export"

# Runtime config (no-op default; Helm chart ConfigMap overlays /srv/runtime-config.js
# with the proxy-enabled version for self-hosted deploys).
cp runtime-config.js "$DIST/"

# Permanent JS modules (apps/web/js/ — PRD R2 "JS keeps the hands").
mkdir -p "$DIST/apps/web/js"
cp apps/web/js/capture.js           "$DIST/apps/web/js/"
cp apps/web/js/transformers-host.js "$DIST/apps/web/js/"
cp apps/web/js/ort-web-loader.js    "$DIST/apps/web/js/"
cp apps/web/js/bridge-client.js     "$DIST/apps/web/js/"

# Cloudflare Pages response headers (COOP/COEP + CSP)
cp _headers "$DIST/"

# wasm-pack pkg outputs at the paths the engine loaders expect:
mkdir -p "$DIST/crates/nemotron-asr"
cp -r crates/nemotron-asr/pkg "$DIST/crates/nemotron-asr/pkg"

mkdir -p "$DIST/crates/silent-web"
cp -r crates/silent-web/pkg "$DIST/crates/silent-web/pkg"

# ── 2b. wasm hashes manifest (PRD R8) ──────────────────────────────────────────
echo "▸ Writing wasm-hashes.txt manifest into bundle ..."
sha256_bundle() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}';
  else shasum -a 256 "$1" | awk '{print $1}'; fi
}
{
  echo "# Silent Notetaker — deployed wasm sha256 manifest (PRD R8)."
  echo "# Reproduce locally: ./scripts/build-wasm.sh   (see README → Verify the binary)."
  echo "# Format: <sha256>  <path-relative-to-app-root>"
  printf '%s  crates/silent-web/pkg/silent_web_bg.wasm\n' \
    "$(sha256_bundle "$DIST/crates/silent-web/pkg/silent_web_bg.wasm")"
  printf '%s  crates/nemotron-asr/pkg/nemotron_asr_bg.wasm\n' \
    "$(sha256_bundle "$DIST/crates/nemotron-asr/pkg/nemotron_asr_bg.wasm")"
} > "$DIST/wasm-hashes.txt"
cat "$DIST/wasm-hashes.txt"

# Sanity: in-bundle hashes MUST equal what build-wasm.sh just reported.
echo "▸ Cross-checking bundle hashes against the build manifest ..."
DIST_SW="$(sha256_bundle "$DIST/crates/silent-web/pkg/silent_web_bg.wasm")"
DIST_NE="$(sha256_bundle "$DIST/crates/nemotron-asr/pkg/nemotron_asr_bg.wasm")"
if ! grep -q "$DIST_SW" <<< "$WASM_MANIFEST" || ! grep -q "$DIST_NE" <<< "$WASM_MANIFEST"; then
  echo "✗ Bundle wasm hash does not match the freshly-built artifact. Aborting." >&2
  echo "  build manifest:" >&2; echo "$WASM_MANIFEST" >&2
  echo "  bundle: $DIST_SW  silent_web   $DIST_NE  nemotron_asr" >&2
  exit 1
fi
echo "✓ Bundle wasm == freshly-built wasm."

echo "▸ Bundle contents:"
find "$DIST" -type f | sort
echo ""
du -sh "$DIST"
