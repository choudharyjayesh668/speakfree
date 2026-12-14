# SpeakFree

SpeakFree is a lightweight, MIT-licensed macOS system-wide voice dictation utility powered by the Google Gemini Developer API. Click inside any editable text field in any application, hold **Fn**, speak, and release — SpeakFree transcribes your speech and inserts the formatted text directly at your cursor.

## System-wide dictation & background operation

- **Works everywhere:** Dictate directly into Safari, Chrome, Brave, ChatGPT, WhatsApp, Slack, Discord, Apple Notes, Microsoft Word, VS Code, IntelliJ IDEA, WebStorm, Terminal, Codex, Devin and other macOS text fields.
- **Background utility:** Closing the Settings window keeps SpeakFree running in the menu bar and Dock (with an option in **Settings → General** to hide the Dock icon). Only **Quit SpeakFree** (`⌘Q`) terminates background operation.
- **Zero idle microphone recording:** Microphone capture runs only while you are actively dictating.
- **Multi-Space & multi-monitor:** The Settings window opens on whichever desktop Space is active without yanking you to another Space, and the floating recording overlay tracks your active screen and fullscreen windows without stealing keyboard focus.
- **Clipboard preservation:** When paste fallback is used, existing multi-format clipboard contents are preserved and restored unless you copied something new during transcription.

## Installation

### Double-click installer (recommended)

1. Double-click **`Install SpeakFree.command`** in Finder (macOS 13 or later, Apple Silicon or Intel; no Xcode, Swift, Python or Homebrew required for prebuilt packages).
2. SpeakFree verifies the bundle, installs to `~/Applications/SpeakFree.app` (cleaning any duplicate `/Applications/SpeakFree.app` when writable), and launches automatically.
3. In **Settings → Gemini**, paste your [Google AI Studio API key](https://aistudio.google.com/apikey), click **Save Key**, select a model (default: **Gemini 3.5 Flash-Lite**), and click **Test Connection**.
4. In **Settings → Privacy**, grant **Microphone** and **Accessibility** permissions.

### Double-click uninstaller

Double-click **`Uninstall SpeakFree.command`** to quit SpeakFree, unregister its login item, remove the application bundle, and optionally remove saved preferences, local history and your Gemini API key from macOS Keychain.

### npm and Bun CLI

```bash
# Install CLI globally (npm or Bun)
npm install -g speakfree
# or
bun add -g speakfree

# Launch SpeakFree (installs cataloged release on first run when available)
speakfree

# Explicit CLI commands
speakfree install
speakfree status
speakfree doctor
speakfree uninstall           # removes app & login item; keeps settings/key
speakfree uninstall --purge   # also removes settings, history & Keychain key

# Remove CLI package separately (does not remove SpeakFree.app)
npm uninstall -g speakfree
# or
bun remove -g speakfree
```

> **Package-manager lifecycle note:** `npm uninstall -g speakfree` and `bun remove -g speakfree` remove only the CLI package; package managers do not reliably uninstall external macOS `.app` bundles or Login Items (and lifecycle scripts may be blocked). Always run `speakfree uninstall` or **`Uninstall SpeakFree.command`** to remove SpeakFree cleanly.

## Privacy and Gemini API requirements

Dictation requires an **internet connection** and your own Gemini API key, stored securely in macOS Keychain. When you finish speaking, SpeakFree encodes only that session's audio clip as FLAC and sends it with your optional language hint and built-in technical vocabulary hints directly to `generativelanguage.googleapis.com`.

- Clipboard contents, active window contents, custom dictionary rules and unrelated user data are **not** sent to Google.
- Temporary audio files are deleted immediately after processing.
- Local transcription history is **disabled by default** and exists only as a secondary backup.
- Google handles requests under your Google AI Studio project's terms and billing tier: on Google's Free Tier, inputs may be used to improve Google products and stricter rate limits apply; on Paid Tiers, inputs are not used to improve Google products. See [Google's Gemini API Terms](https://ai.google.dev/gemini-api/terms#data-use).

Existing downloaded model weights from SpeakFree 0.1.0 (`~/Library/Application Support/SpeakFree/Models` or `build/weights`) are preserved and never deleted automatically.

## Local development build & verification

```bash
scripts/build-app.sh
open build/SpeakFree.app
scripts/test.sh
node --test distribution/test/*.test.mjs
```

See [Installation and CLI](docs/installation.md), [Architecture](docs/architecture.md), [Performance and model comparison](docs/performance.md), [Verification checklist](docs/testing.md), [Model terms](docs/model-licensing.md), [Troubleshooting](docs/troubleshooting.md), [Contributing](CONTRIBUTING.md) and [Security](SECURITY.md).
