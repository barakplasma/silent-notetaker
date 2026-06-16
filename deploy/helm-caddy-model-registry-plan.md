# Helm chart + Caddy Containerfile + AI model registry proxy

## Context

`silent-notetaker` is a **static** browser app (vanilla JS + Rust→WASM) whose ML
inference runs entirely client-side via transformers.js, onnxruntime-web (ort-web),
and sherpa-onnx. Today it ships to Cloudflare Pages (`deploy-cloudflare.sh` builds a
`dist/`) and at runtime the **browser** streams 0.9–2.7 GB of model weights directly
from `huggingface.co` / `cdn-lfs.huggingface.co`, plus the transformers.js library
from `cdn.jsdelivr.net` and the ort-web WASM runtime from `cdn.pyke.io`.

We want a **self-hostable** package: a Containerfile running Caddy that serves the same
`dist/` AND acts as a **same-origin caching reverse proxy** (an "AI model registry
proxy") in front of HuggingFace and the two CDNs — so the browser fetches everything
from one origin, weights are cached on a persistent volume, and the deploy works in
locked-down networks. Shipped as a Helm chart.

Key fact from exploration: **all model URLs are built in JS, and the engine loaders
already honor `window.__*` override globals** (`__NEMOTRON_MODEL_BASE`, `TITANET_URL`,
etc.). So wiring is small — feed those globals (plus the two transformers.js `env`
knobs that are never currently set) from one runtime-config file. No Rust/registry
changes needed.

Decisions confirmed with user: proxy fronts **HF + both CDNs** (fully self-contained,
CSP collapses to `'self'`); models **cached on a persistent volume** (Souin); Claude
`bridge.py` is **out of scope** for this cut.

> Implementation will run on **Sonnet** (per the request to switch after planning).

## Approach

Everything is flag-gated: when the proxy is disabled, `runtime-config.js` is a no-op and
every loader falls through to its current direct-HF default — the Cloudflare path stays
byte-identical and untouched.

### 1. `Containerfile` (multi-stage, Caddy + Souin cache) — NEW
- **builder** stage: `rust:1.95.0` (matches `rust-toolchain.toml`), pinned `wasm-pack`,
  `wasm32-unknown-unknown` target. Run the new `scripts/assemble-dist.sh` to build wasm
  and assemble `dist/` (no model weights — deploy-gate forbids them and they're huge).
- **caddy-builder** stage (when `WITH_CACHE=true`, default): `caddy:2-builder` running
  `xcaddy build --with github.com/caddyserver/cache-handler` (pin versions). Caddy core
  has no response cache; Souin provides on-disk caching of the multi-GB weights.
- **final** stage: `caddy:2-alpine`, copy custom `caddy` binary + `dist/`→`/srv` +
  `Caddyfile`. `EXPOSE 8080`, healthcheck on `/healthz`.
- Build args: `WITH_CACHE=true`, `RUN_DEPLOY_GATE=false`, pinned Caddy/Souin/wasm-pack
  versions. Add `.dockerignore` (exclude `dist/`, `target/`, `.git/`, `*.onnx`).

### 2. `Caddyfile` (`:8080`) — NEW
- Global: `{ order cache before reverse_proxy }`, `admin off`, `auto_https off`
  (TLS at Ingress), Souin cache block → `/data/cache` with size/TTL knobs.
- Site-wide `header` block on every response: `Cross-Origin-Opener-Policy same-origin`,
  `Cross-Origin-Embedder-Policy require-corp`, `Cross-Origin-Resource-Policy same-origin`,
  and the CSP (self-contained variant — see §5). `handle /healthz` → `respond 200`.
- **Proxy routes** (cache enabled, `header_up Host <upstream>`, strip Cookie/Set-Cookie,
  range passthrough). LFS 302 handling = **two prefixes + Location rewrite** so the
  browser only ever sees same-origin 200s:
  - `handle_path /_hf/*` → `https://huggingface.co`, with
    `header_down Location "https://cdn-lfs.huggingface.co/" "/_lfs/"` (and `cdn-lfs-us-1`).
  - `handle_path /_lfs/*` → `https://cdn-lfs.huggingface.co` (where the multi-GB bodies
    live; long TTL — revisions are content-pinned SHAs → immutable).
  - `handle_path /_jsdelivr/*` → `https://cdn.jsdelivr.net` (transformers.js lib).
  - `handle_path /_pyke/*` → `https://cdn.pyke.io` (ort-web runtime).
- **Static fallback**: `handle { root * /srv; file_server; try_files {path} /index.html }`
  (Caddy serves `application/wasm` + range by default). Static app keeps `no-cache`;
  Souin caching applies only to the proxy routes.

### 3. `runtime-config.js` — NEW (in-repo default + Helm ConfigMap override)
Tiny script loaded synchronously in `index.html` `<head>` before any engine import.
When proxy enabled, sets from `location.origin`:
`__NEMOTRON_MODEL_BASE` = `<origin>/_hf/lokkju/.../resolve/<sha>/`,
`TITANET_URL` = `<origin>/_hf/FluffyBunnies/titanet-small-onnx/resolve/<sha>/titanet.onnx`,
`__SN_TF_REMOTE_HOST` = `<origin>/_hf/`, `__SN_TF_PATH_TEMPLATE` = `{model}/resolve/{revision}/`,
`__SN_ORT_BASE` = `<origin>/_pyke/`, `__SN_TF_LIB` = `<origin>/_jsdelivr/npm/@huggingface/transformers@3/...`.
Disabled → near-empty no-op file.

### 4. App wiring (small, flag-gated) — MODIFY
- `index.html`: add `<script src="/runtime-config.js"></script>` in `<head>`; at the two
  transformers.js import sites (~line 1750 worker source, ~line 3899 Voxtral) set
  `env.remoteHost`/`env.remotePathTemplate` from the globals when present; optionally use
  `__SN_TF_LIB` for the jsdelivr import URL.
- `apps/web/js/transformers-host.js`: thread `remoteHost`/`pathTemplate` through the
  existing `configure` message and apply in `init` (worker-source string has no `window`).
- `question-worker.js`: apply `remoteHost`/`pathTemplate` to `env` in `load()`.
- `apps/web/js/ort-web-loader.js`: set `ort.env.wasm.wasmPaths = __SN_ORT_BASE` inside the
  existing `apply(ort)` trap.
- `sensevoice-engine.js`: make hardcoded `SPACE_BASE` overridable via `__SN_SENSEVOICE_BASE`.
- **No change** to `nemotron-engine.js` (already reads `__NEMOTRON_MODEL_BASE`, override
  bypasses the same-origin probe) or `diarization-engine.js` (reads `TITANET_URL`).

### 5. CSP (proxy mode) — Caddy-side only, do NOT touch `_headers`
The existing CSP is generated by `xtask gen-headers` and kept byte-identical across
`_headers` / `server/src/main.rs` / `coi-server.py` (parity test). The Caddy deploy is a
**new serving surface** not covered by that test, so set its CSP independently in the
Caddyfile (Helm-templated). Self-contained variant: `connect-src 'self' blob: data:`;
`script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval' blob:` (drop jsdelivr/pyke because
the lib/ort imports are proxied same-origin). Toggle `csp.dropExternalOrigins=false`
re-emits the current external-origin CSP for a hybrid fallback. Leave gen-headers /
`_headers` / Rust+Python servers untouched so the Cloudflare path + parity test still pass.

### 6. Helm chart — NEW `deploy/helm/silent-notetaker/`
`Chart.yaml`, `values.yaml`, `templates/`: `_helpers.tpl`, `configmap-caddyfile.yaml`,
`configmap-runtime-config.yaml`, `deployment.yaml` (port 8080; mounts Caddyfile→
`/etc/caddy/Caddyfile`, runtime-config.js→`/srv/runtime-config.js` via subPath, cache
PVC→`/data/cache`; liveness/readiness on `/healthz`), `service.yaml` (ClusterIP 80→8080),
`ingress.yaml` (host/TLS terminate here), `pvc-cache.yaml` (RWO, default ~20 Gi to hold
Voxtral 2.7 GB + Whisper + Nemotron + headroom), `NOTES.txt`, `tests/test-coi-headers.yaml`.
`values.yaml`: image, `replicaCount: 1` (RWO + big cache), `resources`,
`cache.{enabled,size,ttl,storageClass}`, `proxy.{enabled:true, proxyBase:"", upstreams.*}`,
`ingress.{enabled,host,tls}`, `csp.dropExternalOrigins:true`.

### 7. `scripts/assemble-dist.sh` — NEW (DRY)
Factor the "build wasm + assemble dist + write wasm-hashes.txt" body out of
`deploy-cloudflare.sh` so both the Containerfile and the Cloudflare script call it,
preventing the copied file-list from drifting. `deploy-cloudflare.sh` becomes
`assemble-dist.sh && deploy-gate && wrangler`.

## Critical files
Create: `Containerfile`, `Caddyfile`, `runtime-config.js`, `.dockerignore`,
`scripts/assemble-dist.sh`, `deploy/helm/silent-notetaker/**`, `deploy/README.md`.
Modify: `index.html`, `apps/web/js/transformers-host.js`, `question-worker.js`,
`apps/web/js/ort-web-loader.js`, `sensevoice-engine.js`, `deploy-cloudflare.sh`.

## Verification
- `podman build -t silent-notetaker:dev -f Containerfile .` then
  `podman run --rm -p 8080:8080 -v sn-cache:/data/cache silent-notetaker:dev`.
- `curl -sI localhost:8080/` → COOP `same-origin`, COEP `require-corp`, CSP `connect-src 'self'`.
- `curl -sI localhost:8080/crates/silent-web/pkg/silent_web_bg.wasm` → `application/wasm`;
  `curl -sI localhost:8080/runtime-config.js` → 200 (ConfigMap overlay).
- Proxy + cache on a SMALL file (tokenizer 251 KB, not the 881 MB encoder):
  `curl -sI ".../_hf/lokkju/.../resolve/<sha>/tokenizer.model"` twice → Souin
  `Cache-Status` HIT on the second, `/data/cache` grows. Confirm `-L` follow of the
  encoder stays same-origin (`Location` rewritten to `/_lfs/...`, no `huggingface.co`).
- Browser: `crossOriginIsolated === true`; Network tab shows `encoder.onnx` from
  `localhost:8080/_hf|_lfs/...`, not `huggingface.co`; reload served from cache.
- Helm: `helm lint deploy/helm/silent-notetaker`;
  `helm template ... --set proxy.enabled=true | kubectl apply --dry-run=client -f -`;
  kind/minikube `helm install` + port-forward + rerun curl checks; `helm test`.
- Flag-off regression: `--set proxy.enabled=false` → no-op runtime-config → model fetches
  go to `huggingface.co` directly (current behavior preserved).

## Out of scope
Claude `bridge.py` sidecar (can be added later via a `bridge.enabled` toggle + Secret).
No changes to the Rust/Python dev servers, `registry/models.toml`, or `xtask gen-headers`.
