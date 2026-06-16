// runtime-config.js — synchronous proxy config (loaded in <head> before engine imports).
//
// Default (this file): no-op. Every engine loader falls through to its built-in CDN /
// HuggingFace defaults, preserving the Cloudflare Pages path byte-for-byte.
//
// Self-hosted (Helm): the Helm chart mounts a ConfigMap version of this file at
// /srv/runtime-config.js that sets the globals below, wiring every loader to the
// same-origin caching reverse proxy so the browser never fetches from huggingface.co,
// cdn.jsdelivr.net, or cdn.pyke.io directly.
//
// Globals set by the proxy-enabled ConfigMap version:
//   window.__NEMOTRON_MODEL_BASE    — nemotron-engine.js model base URL
//   window.TITANET_URL              — diarization-engine.js titanet.onnx URL
//   window.__SN_TF_REMOTE_HOST     — transformers.js env.remoteHost (/_hf/ prefix)
//   window.__SN_TF_PATH_TEMPLATE   — transformers.js env.remotePathTemplate
//   window.__SN_ORT_BASE           — ort.env.wasm.wasmPaths (/_pyke/ prefix)
//   window.__SN_TF_LIB             — proxied transformers.js v3 CDN URL (Whisper worker)
//   window.__SN_TF_LIB_V4         — proxied transformers.js v4 CDN URL (Voxtral, questions)
//   window.__SN_SENSEVOICE_BASE    — sensevoice-engine.js sherpa artifacts base URL
(function () {
  // Proxy disabled — each engine loader uses its built-in CDN / HF defaults.
})();
