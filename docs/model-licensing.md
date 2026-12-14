# Model terms and licenses

SpeakFree application source code is MIT-licensed (see `LICENSE`). SpeakFree 0.2.0 bundles no third-party C++ inference binaries or local model weights.

## Google Gemini API models

Speech transcription and formatting are performed via the official Google Gemini Developer API using the user's own API key:

| Model ID | API Surface | Supported SpeakFree Modes | Notes |
| --- | --- | --- | --- |
| `gemini-3.5-flash-lite` | `models/...:generateContent` | All output modes (Default) | Low-latency, low-cost multimodal model; handles transcription, cleanup, Romanized Hindi and translation in one request |
| `gemini-3.6-flash` | `models/...:generateContent` | All output modes | Higher-capacity multimodal reasoning model for complex formatting or noisy speech |
| `gemini-3.5-transcribe` | `interactions` | Raw transcription only | Dedicated speech-to-text model with custom vocabulary biasing |
| `gemini-transcribe-1` | `interactions` | Raw transcription only | Current dedicated speech-to-text model with custom vocabulary biasing |
| `gemini-3.5-transcribe-live` | `BidiGenerateContent` WebSocket | CLI live benchmark (`--benchmark-audio`) | Streaming transcription benchmark target |
| `gemini-transcribe-live-1` | `BidiGenerateContent` WebSocket | CLI live benchmark (`--benchmark-audio`) | Current streaming transcription benchmark target |

Use of the Gemini API is governed by your Google AI Studio project and [Google's Gemini API Terms of Service](https://ai.google.dev/gemini-api/terms#data-use). On Google's Free Tier, API inputs may be used to improve Google products and stricter rate limits apply. On Paid Tiers, inputs are not used to improve Google products.
