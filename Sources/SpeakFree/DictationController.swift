import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI
import SpeakFreeCore

enum Stage: Equatable {
    case idle, preparing, recording, transcribing, inserted, noTarget, error

    var title: String {
        switch self {
        case .idle: return "Ready"
        case .preparing: return "Starting microphone"
        case .recording: return "Recording"
        case .transcribing: return "Transcribing with Gemini"
        case .inserted: return "Inserted"
        case .noTarget: return "No text field selected"
        case .error: return "Dictation paused"
        }
    }

    var icon: String {
        switch self {
        case .idle: return "waveform"
        case .preparing, .recording: return "mic.fill"
        case .transcribing: return "waveform"
        case .inserted: return "checkmark.circle.fill"
        case .noTarget, .error: return "exclamationmark.circle"
        }
    }

    var active: Bool { self == .preparing || self == .recording || self == .transcribing }
}

enum GeminiConnection: Equatable {
    case untested, checking, verified, failed(String)

    var label: String {
        switch self {
        case .untested: return "Untested"
        case .checking: return "Checking…"
        case .verified: return "Model available"
        case .failed(let message): return message
        }
    }
}

@MainActor
final class DictationController: NSObject, ObservableObject, NSMenuDelegate, NSWindowDelegate {
    @Published var preferences = Preferences.load() {
        didSet {
            preferences.save()
            if oldValue.geminiModel != preferences.geminiModel { resetConnection() }
            if oldValue.shortcut != preferences.shortcut {
                shortcutState = ShortcutState()
                registerShortcut()
            }
            if oldValue.hideDockIcon != preferences.hideDockIcon {
                NSApp.setActivationPolicy(preferences.hideDockIcon ? .accessory : .regular)
            }
        }
    }
    @Published private(set) var stage: Stage = .idle
    @Published private(set) var overlayMessage: String?
    @Published private(set) var levels = Array(repeating: Float(0), count: 12)
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var history: [HistoryEntry] = []
    @Published private(set) var keyStatus: GeminiKeychain.Status = .missing
    @Published private(set) var connection: GeminiConnection = .untested
    @Published private(set) var lastUsage: GeminiUsage?
    @Published var geminiKeyDraft = ""
    @Published var showGeminiKey = false
    @Published private(set) var microphones: [Microphone] = []
    @Published private(set) var shortcutWarning: String?
    @Published private(set) var settingsMessage: String?
    @Published private(set) var accessibilityGranted = false
    @Published private(set) var loginEnabled = SMAppService.mainApp.status == .enabled
    @Published var page: SettingsPage? = .general
    @Published var confirmHistory = false

    private let keychain = GeminiKeychain()
    private let gemini = GeminiClient()
    private let overlay = RecordingOverlay()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var settingsWindow: NSWindow?
    private var hotkey: GlobalShortcut?
    private var shortcutState = ShortcutState()
    private let accessibility = AccessibilityPermission()
    private var showingAccessibilityWarning = false
    private var recorder: AudioRecorder?
    private var files: SessionFiles?
    private var target: FocusTarget?
    private var session: UUID?
    private var sessionPreferences: Preferences?
    private var sessionKey: String?
    private var lastTranscript: String?
    private var activeTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var meter: Timer?
    private var started: TimeInterval = 0
    private var connectionTask: Task<Void, Never>?

    override init() {
        super.init()
        statusItem.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "SpeakFree")
        statusItem.button?.toolTip = "SpeakFree"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        hotkey = GlobalShortcut { [weak self] pressed in self?.shortcut(pressed: pressed) }
        registerShortcut()
        keyStatus = keychain.status()
        refresh()
        if let data = try? Data(contentsOf: AppPaths.history),
           let saved = try? JSONDecoder().decode([HistoryEntry].self, from: data) { history = saved }
    }

    func refresh() {
        refreshAccessibility()
        microphones = Microphone.available()
        loginEnabled = SMAppService.mainApp.status == .enabled
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        menu.removeAllItems()
        let recording = stage == .recording || stage == .preparing
        add("Status · " + stage.title, to: menu)
        if stage.active && !recording {
            add("Cancel dictation", to: menu, action: #selector(cancel))
        } else {
            add(recording ? "Stop dictation" : "Start dictation", to: menu, action: #selector(toggle))
        }
        if lastTranscript != nil { add("Copy last transcript", to: menu, action: #selector(copyLast)) }
        menu.addItem(.separator())
        add(preferences.geminiModel.name + (keyStatus == .missing ? " · API key needed" : ""), to: menu)
        let mic = microphones.first { $0.id == preferences.microphone }?.name
        add("Microphone · " + (mic ?? (preferences.microphone.isEmpty ? "System default" : "Unavailable")), to: menu)
        menu.addItem(.separator())
        add("Open SpeakFree", to: menu, action: #selector(openSpeakFree))
        add("Transcription history", to: menu, action: #selector(showHistory))
        add("Settings…", to: menu, action: #selector(showSettingsFromMenu), key: ",")
        let loginItem = NSMenuItem(title: "Launch at login", action: #selector(toggleLoginFromMenu), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = loginEnabled ? .on : .off
        menu.addItem(loginItem)
        add("Check for updates…", to: menu, action: #selector(checkUpdates))
        menu.addItem(.separator())
        add("Quit SpeakFree", to: menu, action: #selector(quit), key: "q")
    }

    private func add(_ title: String, to menu: NSMenu, action: Selector? = nil, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    func showSettings(_ newPage: SettingsPage? = nil) {
        refresh()
        if let newPage { page = newPage }
        if page == .gemini { keyStatus = keychain.status() }
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 570),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "SpeakFree Settings"
            window.minSize = NSSize(width: 710, height: 505)
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.delegate = self
            window.contentView = NSHostingView(rootView: SettingsView(app: self))
            centerOnActiveScreen(window)
            window.setFrameAutosaveName("SpeakFreeSettings")
            settingsWindow = window
        }
        guard let window = settingsWindow else { return }
        if !window.isVisible {
            let onKnownScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(window.frame) }
            if !onKnownScreen { centerOnActiveScreen(window) }
        } else if !window.isOnActiveSpace {
            // Detach before activating so macOS does not yank the user back to another Space.
            window.orderOut(nil)
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func centerOnActiveScreen(_ window: NSWindow) {
        guard let screen = RecordingOverlay.activeScreen() else {
            window.center()
            return
        }
        let visible = screen.visibleFrame
        let size = window.frame.size
        let x = visible.midX - size.width / 2
        let y = visible.midY - size.height / 2
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    @objc private func openSpeakFree() { showSettings(.general) }
    @objc private func showHistory() { showSettings(.history) }
    @objc private func showSettingsFromMenu() { showSettings() }
    @objc private func toggleLoginFromMenu() { setLogin(!loginEnabled) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func copyLast() {
        if let lastTranscript { Self.copy(lastTranscript) }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func toggle() {
        if stage == .recording || stage == .preparing { stop() }
        else if !stage.active { start() }
    }

    private func shortcut(pressed: Bool) {
        let active = stage == .recording || stage == .preparing
        switch shortcutState.event(pressed: pressed, mode: sessionPreferences?.mode ?? preferences.mode, active: active) {
        case .start: if !stage.active { start() }
        case .stop: stop()
        case nil: break
        }
    }

    private func registerShortcut(forceRebind: Bool = false) {
        let registered = hotkey?.register(preferences.shortcut, forceRebind: forceRebind) == true
        shortcutWarning = registered ? nil : "Grant Accessibility access in Settings → Privacy to listen for the Fn key."
    }

    func requestAccessibility() {
        let granted = accessibility.beginSetup()
        updateAccessibility(granted)
    }

    @discardableResult
    func refreshAccessibility() -> Bool {
        let granted = accessibility.refresh()
        updateAccessibility(granted)
        return granted
    }

    private func updateAccessibility(_ granted: Bool) {
        let becameGranted = granted && !accessibilityGranted
        if accessibilityGranted != granted { accessibilityGranted = granted }
        if becameGranted { registerShortcut(forceRebind: true) }
        if granted && showingAccessibilityWarning { setStage(.idle) }
    }

    func requestMicrophone() {
        Task {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            objectWillChange.send()
        }
    }

    private func start() {
        let prefs = preferences
        guard prefs.geminiModel.supports(mode: prefs.output) else {
            fail("This Gemini model supports Raw transcription. Change the output mode or select a Flash model.")
            return
        }
        let key: String
        do {
            guard let stored = try keychain.read() else {
                keyStatus = .missing
                fail("Add your Gemini API key in Settings → Gemini.")
                return
            }
            key = stored
            keyStatus = .saved
        } catch {
            keyStatus = .needsAccess
            fail(error.localizedDescription)
            return
        }
        guard refreshAccessibility() else {
            fail("Review Accessibility access for this SpeakFree build in Settings → Privacy.")
            showingAccessibilityWarning = true
            return
        }
        switch FocusTarget.capture() {
        case .ready(let captured):
            target = captured
        case .secureField:
            target = nil
            fail("Dictation is unavailable in secure text fields.")
            return
        case .noEditableTarget:
            target = nil
            failNoTarget()
            return
        }

        let id = UUID()
        session = id
        sessionPreferences = prefs
        sessionKey = key
        lastTranscript = nil
        setStage(.preparing)
        activeTask = Task { [weak self] in
            guard let self else { return }
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .audio)
            default: allowed = false
            }
            guard !Task.isCancelled, session == id else { return }
            guard allowed else {
                reset()
                fail("Allow microphone access in System Settings → Privacy & Security.")
                return
            }
            do {
                let files = try SessionFiles()
                let recorder = AudioRecorder()
                try recorder.start(output: files.file("recording.caf"), microphone: prefs.microphone)
                self.files = files
                self.recorder = recorder
                started = ProcessInfo.processInfo.systemUptime
                elapsed = 0
                levels = Array(repeating: 0, count: levels.count)
                setStage(.recording)
                meter = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.elapsed = ProcessInfo.processInfo.systemUptime - self.started
                        self.levels = Array(self.levels.dropFirst()) + [self.recorder?.level ?? 0]
                    }
                }
                if let meter { RunLoop.main.add(meter, forMode: .common) }
            } catch {
                reset()
                fail("Could not start the selected microphone.")
            }
        }
    }

    private func stop() {
        if stage == .preparing { cancel(); return }
        guard stage == .recording, let id = session, let files, let prefs = sessionPreferences,
              let key = sessionKey else { return }
        meter?.invalidate()
        meter = nil
        do {
            let frames = try recorder?.stop() ?? 0
            recorder = nil
            guard frames > 0 else { reset(); fail("No audio was recorded."); return }
        } catch {
            reset()
            fail("Could not save microphone audio.")
            return
        }
        setStage(.transcribing)
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let clip = try await AudioPreparation.uploadClip(from: files.file("recording.caf"), in: files)
                try Task.checkCancellation()
                let transcript = try await gemini.transcribe(audio: clip.data, mimeType: AudioPreparation.mimeType,
                    key: key, model: prefs.geminiModel, mode: prefs.output, languageHint: prefs.language,
                    translationLanguage: prefs.translationLanguage, vocabulary: DictationVocabulary.technicalTerms,
                    alwaysUseLatinScript: prefs.alwaysUseLatinScript)
                try Task.checkCancellation()
                guard session == id else { return }
                let formatted = prefs.output == .raw ? transcript.text :
                    DictationVocabulary.applyLocalDictionary(prefs.dictionary, to: transcript.text)
                let final = LatinScript.normalize(formatted, enabled: prefs.alwaysUseLatinScript)
                lastUsage = transcript.usage
                lastTranscript = final
                if preferences.history { saveHistory(final, language: prefs.language) }
                try await TextInsertion.insert(final, target: target)
                guard session == id else { return }
                reset()
                showInserted()
            } catch is CancellationError {
                if session == id { reset(); setStage(.idle) }
            } catch {
                if session == id { reset(); fail(error.localizedDescription) }
            }
        }
    }

    @objc func cancel() {
        activeTask?.cancel()
        reset()
        setStage(.idle)
    }

    func shutdown() async {
        let processing = activeTask
        let testing = connectionTask
        resetConnection()
        clearKeyDraft()
        cancel()
        await processing?.value
        await testing?.value
    }

    private func reset() {
        recorder?.discard()
        recorder = nil
        meter?.invalidate()
        meter = nil
        files = nil
        target = nil
        session = nil
        sessionPreferences = nil
        sessionKey = nil
        activeTask = nil
    }

    private func setStage(_ stage: Stage, message: String? = nil) {
        hideTask?.cancel()
        showingAccessibilityWarning = false
        self.stage = stage
        overlayMessage = message
        statusItem.button?.image = NSImage(systemSymbolName: stage.icon, accessibilityDescription: "SpeakFree · " + stage.title)
        if stage == .idle { overlay.hide() } else { overlay.show(self, preferredFrame: target?.windowFrame) }
    }

    private func showInserted() {
        setStage(.inserted)
        hideTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            self?.setStage(.idle)
        }
    }

    private func failNoTarget() {
        setStage(.noTarget, message: "Place your cursor in a text field and try again.")
        hideTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            self?.setStage(.idle)
        }
    }

    private func fail(_ message: String) {
        setStage(.error, message: message)
        hideTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(7)) } catch { return }
            self?.setStage(.idle)
        }
    }

    func windowWillClose(_ notification: Notification) { clearKeyDraft() }

    func clearKeyDraft() {
        geminiKeyDraft = ""
        showGeminiKey = false
    }

    func saveGeminiKey() {
        guard !stage.active else { return }
        do {
            try keychain.save(geminiKeyDraft)
            clearKeyDraft()
            keyStatus = .saved
            settingsMessage = nil
            resetConnection()
        } catch { settingsMessage = error.localizedDescription }
    }

    func removeGeminiKey() {
        guard !stage.active else { return }
        do {
            try keychain.remove()
            clearKeyDraft()
            keyStatus = .missing
            settingsMessage = nil
            resetConnection()
        } catch { settingsMessage = error.localizedDescription }
    }

    func testGeminiConnection() {
        guard connectionTask == nil else { return }
        let key: String
        do {
            guard let stored = try keychain.read(allowInteraction: true) else {
                connection = .failed("Save an API key first.")
                return
            }
            key = stored
            keyStatus = .saved
        } catch {
            keyStatus = .needsAccess
            connection = .failed(error.localizedDescription)
            return
        }

        let model = preferences.geminiModel
        connection = .checking
        connectionTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await gemini.testConnection(key: key, model: model)
                try Task.checkCancellation()
                connection = .verified
            } catch {
                if Task.isCancelled { return }
                connection = .failed(error.localizedDescription)
            }
            connectionTask = nil
        }
    }

    private func resetConnection() {
        connectionTask?.cancel()
        connectionTask = nil
        connection = .untested
        lastUsage = nil
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            refresh()
            if enabled && !loginEnabled { settingsMessage = "Allow SpeakFree in System Settings → Login Items." }
        } catch { settingsMessage = error.localizedDescription }
    }

    func clearHistory() {
        do {
            if FileManager.default.fileExists(atPath: AppPaths.history.path) {
                try FileManager.default.removeItem(at: AppPaths.history)
            }
            history = []
            settingsMessage = nil
        } catch { settingsMessage = "Could not clear local history." }
    }

    private func saveHistory(_ text: String, language: String) {
        let updated = [HistoryEntry(text: text, language: language)] + history
        do {
            let staging = AppPaths.root.appendingPathComponent(".history-" + UUID().uuidString)
            guard FileManager.default.createFile(atPath: staging.path, contents: nil,
                                                  attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            defer { try? FileManager.default.removeItem(at: staging) }
            try JSONEncoder().encode(updated).write(to: staging)
            guard Darwin.rename(staging.path, AppPaths.history.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            history = updated
        } catch { settingsMessage = "Could not save local history." }
    }

    @objc private func checkUpdates() {
        showSettings(.about)
        guard let endpoint = Bundle.main.object(forInfoDictionaryKey: "SpeakFreeUpdatesURL") as? String,
              let url = URL(string: endpoint), url.scheme == "https" else {
            settingsMessage = "This local build has no update channel."
            return
        }
        Task {
            do {
                struct Release: Decodable { let tag_name: String }
                let (data, response) = try await URLSession.shared.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let release = try JSONDecoder().decode(Release.self, from: data)
                let latest = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
                let newer = latest.compare(AppPaths.version, options: .numeric) == .orderedDescending
                settingsMessage = newer ? "Version \(latest) is available from your installation source." : "SpeakFree is up to date."
            } catch { settingsMessage = "Could not check for updates." }
        }
    }
}
