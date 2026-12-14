# Verification checklist

## Automated

- `scripts/test.sh` runs Swift Testing suites (`DictationTests`, `AccessibilityPermissionTests`, `GeminiClientTests`, `GeminiLiveBenchmarkTests`) covering:
  - Shortcut hold/toggle state, `Stage.active` / `.inserted` / `.error` transitions, `MainMenu` Edit shortcuts (`⌘X`/`⌘C`/`⌘V`/`⌘A`), `Preferences` round-trip (`hideDockIcon`, `geminiModel`, legacy 0.1.0 JSON compatibility), and `InstanceLock`.
  - Built-in technical vocabulary (`GitHub`, `pull request`, `React`, `Java`, `Spring Boot`, `MongoDB`, `npm`, `Codex`, `SpeakFree`, `QuickQuit`) and local dictionary replacements.
  - `SessionFiles` cleanup, 48 kHz stereo to 16 kHz mono FLAC and PCM conversion, multi-format clipboard snapshot/restore, and missing-focus refusal.
  - Keychain validation, Gemini `generateContent`, `interactions`, `BidiGenerateContent` encoding, Romanized Hindi rules, multilingual outputs, error mapping and task cancellation against `URLProtocol` stubs.
- `node --test distribution/test/*.test.mjs` covers the `speakfree` CLI (`--version`, `--help`, `status`, `doctor`, `uninstall`), download integrity verification, signed bundle install/replace/uninstall, and `.command` / shell script validation (`bash -n` and executable permissions).

## Manual acceptance checklist

Live GUI, multi-Space, Accessibility insertion and Gemini API accuracy require manual verification in a desktop macOS session:

1. **Installation & Uninstallation:**
   - Double-click **`Install SpeakFree.command`** in Finder (including from a path containing spaces) and confirm it checks macOS/architecture, installs to `~/Applications/SpeakFree.app` without compiling or requiring Xcode, and launches SpeakFree.
   - Double-click **`Uninstall SpeakFree.command`** and confirm it stops SpeakFree, removes its login item, deletes the app bundle, and prompts before removing preferences/history/Keychain data.
   - Verify CLI flows (`npm install -g` / `bun add -g` from local tarball or package, `speakfree`, `speakfree status`, `speakfree uninstall`, `npm uninstall -g speakfree` / `bun remove -g speakfree`) and repeat-run idempotency.

2. **Background operation, Spaces & Windows:**
   - Verify clicking the red close button closes only Settings while SpeakFree remains active in the menu bar/Dock.
   - Verify **Open SpeakFree**, **Settings…**, **Start/Stop dictation**, **Status**, **Launch at login** and **Quit SpeakFree** in the menu bar menu.
   - Toggle **Hide Dock icon (menu bar only)** in **Settings → General** and verify the Dock icon appears/disappears dynamically.
   - Test across multiple macOS Spaces, external monitors, Stage Manager, minimized windows and Dock icon clicks (confirming existing window restores on the active Space without duplicating windows or yanking desktops).
   - Launch a second copy while running in the background and confirm it activates the existing instance rather than creating a duplicate process.

3. **System-wide voice typing & overlay (with your Gemini API key):**
   - Configure your key in **Settings → Gemini** (`⌘V` paste, show/hide toggle, **Test Connection**) and grant Microphone + Accessibility in **Settings → Privacy**.
   - With Settings closed, click inside editable fields across Safari, Google Chrome, Brave, ChatGPT, WhatsApp, Slack, Discord, Apple Notes, Microsoft Word, VS Code, IntelliJ IDEA, WebStorm, Terminal, Codex and Devin; hold `Fn`, speak, and release.
   - Confirm text inserts directly at the cursor without bringing SpeakFree forward, without triggering Enter/submit, and without overwriting existing text or rich clipboard contents; confirm the overlay shows waveform, duration, transcribing, and `"Inserted"` before vanishing.
   - Test password fields (`AXSecureTextField` refusal), switching apps mid-transcription (refusal + `Copy last transcript` fallback), and Launch at login.
   - Dictate English, Indian English, Hindi, Hinglish (Romanized), Spanish and French containing `GitHub`, `pull request`, `React`, `Java`, `Spring Boot`, `MongoDB`, `npm`, `Codex`, `SpeakFree` and `QuickQuit`.
   - Test invalid API key, offline network error, and menu bar **Cancel dictation**.
