# Containerfile — Silent Notetaker self-hosted image.
#
# Three stages:
#   builder       — Rust 1.95.0 + wasm-pack → builds wasm + assembles dist/
#   caddy-builder — xcaddy + Souin cache-handler plugin → custom caddy binary
#   final         — caddy:2-alpine with dist/ + Caddyfile + custom caddy
#
# Build:
#   podman build -t silent-notetaker:dev -f Containerfile .
#
# Run (with persistent cache volume):
#   podman run --rm -p 8080:8080 -v sn-cache:/data/cache silent-notetaker:dev
#
# Cross-origin isolation check:
#   curl -sI localhost:8080/ | grep -E 'coop|coep|csp'
#
# Build args (pin versions for reproducible images):
#   WASM_PACK_VERSION   wasm-pack release tag  (default: 0.13.1)
#   CADDY_VERSION       Caddy release tag       (default: 2.9.1)
#   SOUIN_VERSION       cache-handler tag       (default: 1.7.4)

ARG WASM_PACK_VERSION=0.13.1
ARG CADDY_VERSION=2.9.1
ARG SOUIN_VERSION=1.7.4

# ── Stage 1: build wasm + assemble dist/ ──────────────────────────────────────
# Matches rust-toolchain.toml channel (1.95.0) for reproducible wasm hashes.
FROM rust:1.95.0 AS builder

ARG WASM_PACK_VERSION

# wasm-pack bundles wasm-bindgen + wasm-opt; pin to match the reproducibility
# pins in scripts/build-wasm.sh so the container produces the same bytes as a
# local clone.
RUN cargo install wasm-pack --version "${WASM_PACK_VERSION}" --locked

# wasm32 target is installed by rust-toolchain.toml on a normal dev checkout;
# the official rust image does not read it, so install explicitly.
RUN rustup target add wasm32-unknown-unknown

WORKDIR /app
COPY . .

# scripts/assemble-dist.sh calls build-wasm.sh (reproducible RUSTFLAGS) and
# copies all static assets into dist/.  deploy-gate is skipped (no cargo
# xtask needed in the container path — gate is a Cloudflare-Pages concern).
RUN ./scripts/assemble-dist.sh

# ── Stage 2: build custom Caddy with Souin cache-handler ─────────────────────
FROM caddy:2-builder AS caddy-builder

ARG CADDY_VERSION
ARG SOUIN_VERSION

RUN xcaddy build "v${CADDY_VERSION}" \
    --with "github.com/caddyserver/cache-handler@v${SOUIN_VERSION}"

# ── Stage 3: final image ──────────────────────────────────────────────────────
FROM caddy:2-alpine AS final

# Replace the stock Caddy binary with our custom one (includes Souin).
COPY --from=caddy-builder /usr/bin/caddy /usr/bin/caddy

# Static app bundle.
COPY --from=builder /app/dist /srv

# Caddyfile (can be overridden by Helm ConfigMap mount at /etc/caddy/Caddyfile).
COPY Caddyfile /etc/caddy/Caddyfile

EXPOSE 8080

# wget is available in caddy:2-alpine via busybox.
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD wget -qO- http://localhost:8080/healthz || exit 1
