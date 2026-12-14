# SpeakFree architecture

SpeakFree is a native macOS utility built with Swift, AppKit and SwiftUI. It runs persistently in the menu bar (and optionally the Dock) without requiring any window to stay open.

## Application lifecycle & window management

- **Background-capable lifecycle:** `AppDelegate.applicationShouldTerminateAfterLastWindowClosed` returns `false`, and the Settings `NSWindow` uses `isReleasedWhenClosed = false`. Clicking the red close button closes only the window; global shortcuts, microphone capture, Gemini transcription, the floating overlay and system-wide text insertion remain active. Only **Quit SpeakFree** (`⌘Q`) ends background operation.
- **Dock icon setting:** `Preferences.hideDockIcon` (default `false`) switches `NSApp.setActivationPolicy` between `.regular` (Dock icon visible, `applicationShouldHandleReopen` restores existing Settings window without creating duplicates) and `.accessory` (menu bar only).
- **Multi-Space, multi-monitor & Stage Manager support:** The Settings window sets `collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]`. When already visible on another Space, `showSettings()` detaches it before activating so macOS does not yank the user back to the old Space, restores minimized windows, ensures the frame sits on a connected screen, and centers on the active screen when needed.
- **Single-instance enforcement:** `InstanceLock` (`flock` on `~/Library/Application Support/SpeakFree/instance.lock`) guarantees one running process. Explicit secondary launches post a distributed reopen notification (`org.speakfree.app.reopen`) and activate the running instance before exiting.

## Floating recording overlay

`RecordingOverlay` uses a nonactivating `NSPanel` (`[.borderless, .nonactivatingPanel]`, `ignoresMouseEvents = true`, `.statusBar` level, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]`) positioned near the bottom center of the active screen (matched against the focused target window's screen, falling back to the cursor screen). It displays the live microphone waveform, recording duration, transcribing spinner, brief `"Inserted"` confirmation toast, and actionable error messages without ever stealing keyboard focus.

## System-wide voice typing

1. On shortcut press, `FocusTarget.capture()` records the frontmost application (`pid`, `bundleID`), optional focused `AXUIElement`, selection range, and focused window frame (`kAXFocusedWindowAttribute`), refusing secure fields (`AXSecureTextField`).
2. `AVAudioEngine` records microphone input into a private `0700` session directory (`SessionFiles`) only during active dictation — never continuously in the background.
3. On release (or second press in Toggle mode), `AudioPreparation` converts the clip to 16 kHz mono FLAC (`<= 14 MB`) and `GeminiClient` sends only the audio, optional language hint and built-in technical vocabulary hints (`DictationVocabulary.technicalTerms`) to `generativelanguage.googleapis.com` over an ephemeral `URLSession` (`RejectRedirects`, `x-goog-api-key` from Keychain).
4. `DictationVocabulary.applyLocalDictionary` applies local spelling replacements on-Mac (unless Raw mode is selected).
5. `TextInsertion.insert()` verifies the original target app is still frontmost (`stillFocused()`) and refuses multiline terminal pastes. For native AppKit text controls it tries direct `kAXSelectedTextAttribute` insertion and verifies the text marker changed; for browsers, Electron apps, JetBrains IDEs, Office, terminals and fallback paths it stages the text on `NSPasteboard.general` after a non-throwing multi-format snapshot, posts `Command+V` via a `.privateState` `CGEventSource` to `.cghidEventTap`, and restores the original clipboard after 350 ms if unmodified by the user.
6. Temporary audio files are deleted immediately after processing. If focus changed during transcription, SpeakFree never brings its main window forward or inserts into the wrong app; the transcript stays available via **Copy last transcript** in the menu bar.

## Gemini API surfaces

- **Multimodal single-request models (`generateContent`):** `gemini-3.5-flash-lite` (default) and `gemini-3.6-flash` with `thinkingLevel: "MINIMAL"`.
- **Dedicated transcription models (`interactions`):** `gemini-3.5-transcribe` and `gemini-transcribe-1` (`store: false`, `mode: "verbatim"`, Raw mode only).
- **Live WebSocket benchmark (`BidiGenerateContent`):** `GeminiLiveBenchmark` (`gemini-3.5-transcribe-live` and `gemini-transcribe-live-1`, CLI benchmark only).
