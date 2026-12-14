# Performance and Gemini model evaluation

## Model comparison and default selection

SpeakFree 0.2.0 evaluated the following official Google Gemini models against official Google API documentation for dictation accuracy, Hinglish/Romanized Hindi support, latency, single-request formatting and cost:

| Model | Identifier | Endpoint | Single-Request Formatting & Romanized Hindi | Official API Pricing (Standard Tier) | Role in SpeakFree |
| --- | --- | --- | --- | --- | --- |
| **Gemini 3.5 Flash-Lite** | `gemini-3.5-flash-lite` | `POST /v1beta/models/...:generateContent` | Yes (`systemInstruction` + `thinkingLevel: "MINIMAL"`) | $0.30 / 1M input tokens, $2.50 / 1M output tokens (Free Tier available) | **Default** |
| **Gemini 3.6 Flash** | `gemini-3.6-flash` | `POST /v1beta/models/...:generateContent` | Yes (`systemInstruction` + `thinkingLevel: "MINIMAL"`) | $0.75 / 1M input tokens, $3.75 / 1M output tokens (introductory through Dec 31, 2026) | Optional higher-capacity model |
| **Gemini 3.5 Transcribe** | `gemini-3.5-transcribe` | `POST /v1beta/interactions` | No (verbatim speech-to-text; Raw mode only) | Dedicated STT tier | Optional raw transcription model |
| **Gemini Transcribe 1** | `gemini-transcribe-1` | `POST /v1beta/interactions` | No (verbatim speech-to-text; Raw mode only) | $1.25 / 1M audio input tokens (~$0.0019/min), $7.50 / 1M output tokens (~$0.0032/min blended; Free Tier available) | Optional raw transcription model |
| **Gemini 3.5 Transcribe Live** / **Gemini Transcribe Live 1** | `gemini-3.5-transcribe-live`, `gemini-transcribe-live-1` | `wss://.../BidiGenerateContent` | No (streaming verbatim speech-to-text) | Live API rates | CLI WebSocket benchmark (`--benchmark-audio`) |

### Why `gemini-3.5-flash-lite` is the default

1. **Single-request transcription and formatting:** A single `generateContent` request with `thinkingLevel: "MINIMAL"` transcribes audio, cleans disfluencies, preserves technical terminology (`GitHub`, `pull request`, `React`, `Spring Boot`, `MongoDB`, etc.) and emits mandatory Romanized Hindi / Hinglish without a second LLM pass.
2. **Cost and rate limits:** At $0.30 per 1M input tokens (with Free Tier availability), it is the lowest-cost multimodal option supporting custom dictation system instructions.
3. **Lightweight audio upload:** Recordings are encoded locally as 16 kHz mono FLAC (`audio/flac`), minimizing upload bytes while keeping payload size below the 14 MB safety ceiling (well inside Gemini's 20 MB inline limit).

### Streaming investigation (`BidiGenerateContent`)

`GeminiLiveBenchmark` implements the WebSocket `BidiGenerateContent` streaming protocol for `gemini-3.5-transcribe-live` and `gemini-transcribe-live-1`. Because SpeakFree inserts text into the focused macOS application only after the user stops speaking (to prevent partial-rewrite cursor corruption and preserve clipboard snapshots), and because the live ASR endpoints return verbatim transcripts without Romanized Hindi formatting instructions, interactive dictation uses a single batch FLAC request while keeping the WebSocket client available for `--benchmark-audio` comparisons.

## Running local benchmarks

Automated unit tests (`scripts/test.sh`) exercise audio conversion, FLAC/PCM sizing, request payloads, WebSocket setup frames and HTTP error mapping against local `URLProtocol` stubs without network calls. Live end-to-end latency and transcription accuracy against Google's servers require your own Gemini API key saved in macOS Keychain:

```bash
build/SpeakFree.app/Contents/MacOS/SpeakFree --benchmark-audio build/fixtures/en-IN.wav gemini-3.5-flash-lite --print-text
build/SpeakFree.app/Contents/MacOS/SpeakFree --benchmark-audio build/fixtures/hi-en.wav gemini-3.5-flash-lite "Romanized Hindi / Hinglish" --print-text
build/SpeakFree.app/Contents/MacOS/SpeakFree --benchmark-audio build/fixtures/hi-IN.wav gemini-transcribe-1 --print-text
build/SpeakFree.app/Contents/MacOS/SpeakFree --benchmark-audio build/fixtures/en-US.wav gemini-transcribe-live-1 --print-text
```

## Bundle footprint

Because SpeakFree 0.2.0 removes `whisper.cpp`, `llama.cpp` and local model weights from the application bundle, the compiled `SpeakFree.app` ships only the native Swift binary, `Info.plist` and `LICENSE` with no `Contents/Helpers` directory.
