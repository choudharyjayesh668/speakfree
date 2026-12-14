# Contributing

Start with the [architecture](docs/architecture.md) and [installation guide](docs/installation.md). Run the Swift and distribution tests before submitting a change. Include the OS version, architecture and Gemini model ID when reporting a regression. For transcription changes, add a reproducible public or synthetic fixture and state whether it represents a live-microphone test or an HTTP stub test.

Use local development builds for testing. Never hardcode or commit API keys, recordings, transcripts, downloaded weights or build artifacts. Preserve existing local user data and permission defaults.
