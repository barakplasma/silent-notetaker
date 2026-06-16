# Silent Notetaker — Self-Hosted Deploy

Self-hosted packaging for Silent Notetaker: a container image (Caddy + Souin
cache) plus a Helm chart that serves the static app AND acts as a same-origin
caching reverse proxy in front of HuggingFace, cdn-lfs.huggingface.co,
cdn.jsdelivr.net, and cdn.pyke.io.

The Cloudflare Pages path (`deploy-cloudflare.sh`) is **unchanged** — the proxy
is opt-in and fully flag-gated via `runtime-config.js`.

---

## Architecture

```
Browser → Caddy :8080
                ├── /         → static app (dist/)
                ├── /healthz  → "OK" 200
                ├── /_hf/*    → https://huggingface.co        (+ LFS rewrite)
                ├── /_lfs/*   → https://cdn-lfs.huggingface.co
                ├── /_jsdelivr/* → https://cdn.jsdelivr.net
                └── /_pyke/*  → https://cdn.pyke.io
```

Souin (on-disk cache via [github.com/caddyserver/cache-handler](https://github.com/caddyserver/cache-handler))
stores proxied responses on a persistent PVC so the 2.7 GB Voxtral weights and
881 MB Nemotron encoder survive pod restarts and serve from disk on re-load.

Wiring is flag-gated: `runtime-config.js` (a `<script>` in `<head>`) sets
`window.__SN_*` globals that every engine loader reads at init time. The
in-repo default is a no-op; the Helm chart mounts a ConfigMap override that
enables the proxy. The Cloudflare Pages deploy copies the no-op version and is
byte-identical to today.

---

## Quick start (Podman / Docker)

```bash
# Build
podman build -t silent-notetaker:dev -f Containerfile .

# Run (persistent cache volume)
podman run --rm -p 8080:8080 \
  -v sn-cache:/data/cache \
  silent-notetaker:dev

# Verify COI headers
curl -sI localhost:8080/ | grep -iE 'coop|coep|csp'

# Verify proxy + cache (small file — tokenizer, not the 881 MB encoder)
NEMOTRON_SHA=95df6c82aa796a3fc793f87633dcdb017ac12c07
curl -sI "localhost:8080/_hf/lokkju/nemotron-speech-streaming-en-0.6b-int8/resolve/${NEMOTRON_SHA}/tokenizer.model"
# Request it again — second response should include: Cache-Status: HIT

# Verify LFS redirect stays same-origin
curl -sIL "localhost:8080/_hf/lokkju/nemotron-speech-streaming-en-0.6b-int8/resolve/${NEMOTRON_SHA}/encoder.onnx" \
  | grep -E '^(HTTP|Location)'
# Location should be /_lfs/... (never huggingface.co)
```

---

## Helm

```bash
# Lint
helm lint deploy/helm/silent-notetaker

# Dry-run template (proxy enabled)
helm template sn deploy/helm/silent-notetaker \
  --set proxy.enabled=true \
  | kubectl apply --dry-run=client -f -

# Install (kind / minikube)
helm install sn deploy/helm/silent-notetaker \
  --set ingress.enabled=true \
  --set ingress.host=silent-notetaker.local

# Port-forward and verify
kubectl port-forward svc/sn-silent-notetaker 8080:80 &
curl -sI localhost:8080/

# Run Helm tests (COI header + proxy route checks)
helm test sn

# Flag-off regression (no proxy → direct HF fetches)
helm upgrade sn deploy/helm/silent-notetaker --set proxy.enabled=false
curl -s localhost:8080/runtime-config.js
# Should be the no-op version (no __SN_TF_REMOTE_HOST)
```

---

## Build args

| Arg | Default | Purpose |
|-----|---------|---------|
| `WASM_PACK_VERSION` | `0.13.1` | wasm-pack version (must match `scripts/build-wasm.sh` pin) |
| `CADDY_VERSION` | `2.9.1` | Caddy release tag |
| `SOUIN_VERSION` | `1.7.4` | [caddyserver/cache-handler](https://github.com/caddyserver/cache-handler) tag |

---

## Helm values reference

See [`helm/silent-notetaker/values.yaml`](helm/silent-notetaker/values.yaml) for
the full set. Key toggles:

| Value | Default | Description |
|-------|---------|-------------|
| `proxy.enabled` | `true` | Enable same-origin caching proxy |
| `cache.enabled` | `true` | Enable Souin on-disk cache |
| `cache.size` | `20Gi` | PVC size (holds Voxtral 2.7 GB + Nemotron 881 MB + headroom) |
| `cache.ttl` | `168h` | Cache TTL (HF LFS blobs are immutable, so longer is fine) |
| `csp.dropExternalOrigins` | `true` | CSP collapses to `'self'` (all CDN traffic proxied) |
| `ingress.enabled` | `false` | Create Ingress (TLS terminates here, not in Caddy) |

---

## Out of scope

- `bridge.py` sidecar (can be added later via a `bridge.enabled` toggle + Secret)
- Changes to the Rust/Python dev servers, `registry/models.toml`, or `xtask gen-headers`
- The Cloudflare Pages path — it is **unchanged**
