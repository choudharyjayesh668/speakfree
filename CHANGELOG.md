# Changelog

## 0.2.0 — Migrate to Google Gemini

- Replaced local Whisper and Qwen inference, bundled C++ helpers and local model download management with direct Google Gemini Developer API integration over `URLSession`.
- Added macOS Keychain API key storage and a **Gemini** settings page with API key input, show/hide toggle, model selection, connection check, latest token usage display and AI Studio links.
- Defaulted to `gemini-3.5-flash-lite` for single-request transcription, formatting and mandatory Romanized Hindi / Hinglish output, alongside `gemini-3.6-flash`, `gemini-3.5-transcribe` and `gemini-transcribe-1` (plus WebSocket live benchmarking for `gemini-3.5-transcribe-live` and `gemini-transcribe-live-1`).
- Added actionable error handling for invalid credentials, access denied, rate limits, exhausted quotas, network failures, timeouts, content filtering and cancellation without duplicate text insertion.
- Updated privacy disclosures, documentation, bundle metadata and tests for Gemini API processing while preserving existing downloaded 0.1.0 model weights untouched.

## 0.1.0 — Local development

- Native macOS menu bar dictation with configurable hold and toggle shortcuts.
- Local Whisper Base and Large V3 Turbo recognition, optional Qwen3 editing, and deterministic Devanagari romanization.
- Nonactivating recording overlay, target-checked text insertion and optional local history.
- Verified model downloads, native bundle assembly, distribution CLI and local verification tooling.
- Refresh Accessibility trust when leaving System Settings or starting dictation. Shortcut attempts use a silent check, and local builds preserve a running app bundle.
