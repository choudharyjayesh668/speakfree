# Security

SpeakFree captures microphone audio only during user-activated recording and sends the encoded clip directly to Google's Gemini Developer API (`https://generativelanguage.googleapis.com`) using the user's own API key stored in the macOS Keychain.

- **Credential isolation:** API keys are stored in the macOS Keychain (`org.speakfree.app.gemini`), passed via the `x-goog-api-key` HTTP/WebSocket header (never in URL query strings), omitted from logs and error messages, and validated before requests are sent.
- **Minimal request payload:** SpeakFree sends only the session audio clip, optional language hint and built-in technical vocabulary hints. Clipboard contents, active window contents, custom dictionary rules and unrelated system metadata are not sent to Google.
- **Ephemeral session handling:** Network requests use an ephemeral `URLSession` with caching and cookies disabled, and redirects are rejected (`RejectRedirects`). Temporary audio files live in a private `0700` session directory and are deleted immediately after processing completes, fails or is cancelled.
- **Opt-in history:** Local transcription history is disabled by default.

For vulnerabilities, use the repository’s private vulnerability reporting channel once one is configured. Until then, share details privately with the maintainer. Remove personal recordings, transcripts, API keys, machine identifiers and secrets from reports.

The local service boundary is the macOS user account, Keychain and Google's Gemini API under your project's terms. Other software with permissions to read the clipboard, inspect processes or access files on the Mac can affect the local boundary. Accessibility and a temporary clipboard snapshot may be required for insertion into another app.