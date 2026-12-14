import AppKit
import AVFoundation
import SwiftUI
import SpeakFreeCore

enum SettingsPage: String, CaseIterable, Identifiable {
    case general = "General"
    case shortcuts = "Keyboard Shortcuts"
    case audio = "Audio & Microphone"
    case language = "Language & Output"
    case gemini = "Gemini"
    case dictionary = "Custom Dictionary"
    case history = "History"
    case privacy = "Privacy"
    case about = "About"

    var id: Self { self }
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "keyboard"
        case .audio: return "mic"
        case .language: return "character.bubble"
        case .gemini: return "mic.badge.plus"
        case .dictionary: return "text.book.closed"
        case .history: return "clock.arrow.circlepath"
        case .privacy: return "lock.shield"
        case .about: return "waveform"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var app: DictationController

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    AppLogoView(size: 28)
                    Text("SpeakFree").font(.system(.headline, weight: .semibold))
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)
                List(SettingsPage.allCases, selection: $app.page) { page in
                    Label(page.rawValue, systemImage: page.icon).tag(page)
                }
                .listStyle(.sidebar)
            }
            .navigationSplitViewColumnWidth(min: 183, ideal: 207)
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                Text((app.page ?? .general).rawValue)
                    .font(.system(size: 26, weight: .semibold))
                    .padding(.horizontal, 24)
                    .padding(.top, 22)
                    .padding(.bottom, 14)
                    .accessibilityAddTraits(.isHeader)
                Divider()
                detail
                if let message = app.settingsMessage {
                    Divider()
                    Text(message).font(.callout).foregroundStyle(.secondary)
                        .padding(.horizontal, 24).padding(.vertical, 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .confirmationDialog("Permanently clear local transcription history?", isPresented: $app.confirmHistory) {
            Button("Clear History", role: .destructive) { app.clearHistory() }
        }
        .onChange(of: app.page) { page in
            if page != .gemini { app.clearKeyDraft() }
        }
    }

    @ViewBuilder private var detail: some View {
        if (app.page ?? .general) == .history {
            history
        } else {
            Form {
                switch app.page ?? .general {
                case .general:
                    Section("Startup & Appearance") {
                        Toggle("Open SpeakFree at login", isOn: Binding(get: { app.loginEnabled }, set: app.setLogin))
                        Toggle("Hide Dock icon (menu bar only)", isOn: $app.preferences.hideDockIcon)
                        Text("SpeakFree keeps running in the menu bar when you close this window.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Set up dictation") {
                        LabeledContent("Gemini API key", value: keyStatus)
                        Button("Open Gemini Settings") { app.page = .gemini }
                        Button("Review Permissions") { app.page = .privacy }
                    }
                case .shortcuts:
                    Section("Global shortcut") {
                        Picker("Recording mode", selection: $app.preferences.mode) {
                            ForEach(RecordingMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        LabeledContent("Recording key", value: "Fn (Globe)")
                        Text("Press and hold the Fn key alone (or tap Fn in Toggle mode) to dictate. No other key is used.")
                            .font(.callout).foregroundStyle(.secondary)
                        Text("Tip: In System Settings → Keyboard, set “Press 🌐 key to” to “Do Nothing” if short presses open Emoji.")
                            .font(.caption).foregroundStyle(.secondary)
                        if let warning = app.shortcutWarning {
                            Text(warning).foregroundStyle(.secondary)
                        }
                    }.disabled(app.stage.active)
                case .audio:
                    Section("Input device") {
                        Picker("Microphone", selection: $app.preferences.microphone) {
                            Text("System default").tag("")
                            if !app.preferences.microphone.isEmpty,
                               !app.microphones.contains(where: { $0.id == app.preferences.microphone }) {
                                Text("Unavailable device").tag(app.preferences.microphone)
                            }
                            ForEach(app.microphones) { Text($0.name).tag($0.id) }
                        }
                        Button("Refresh Devices", action: app.refresh)
                    }
                case .language:
                    Section("Speech and output") {
                        Picker("Language hint", selection: $app.preferences.language) {
                            ForEach(Self.languages, id: \.code) { Text($0.name).tag($0.code) }
                        }
                        Picker("Output mode", selection: $app.preferences.output) {
                            ForEach(OutputMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Toggle("Always Use Latin Script", isOn: $app.preferences.alwaysUseLatinScript)
                        Text("Writes Hindi, Hinglish, and other non-Latin speech using the Latin alphabet without translating.")
                            .font(.caption).foregroundStyle(.secondary)
                        if app.preferences.output == .translation {
                            Picker("Translate to", selection: $app.preferences.translationLanguage) {
                                ForEach(Self.languages.filter { $0.code != "auto" }, id: \.name) { Text($0.name).tag($0.name) }
                            }
                        }
                        if !app.preferences.geminiModel.supports(mode: app.preferences.output) {
                            Text("Select a Flash model in Gemini settings to use this output mode.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                case .gemini:
                    geminiSettings
                case .dictionary:
                    Section("Preferred spellings") {
                        Text("Use one term or replacement per line, such as github=GitHub. These replacements stay on this Mac.")
                            .font(.callout).foregroundStyle(.secondary)
                        TextEditor(text: $app.preferences.dictionary)
                            .font(.system(.body, design: .monospaced))
                            .frame(minHeight: 175)
                            .accessibilityLabel("Custom dictionary entries")
                    }
                case .privacy:
                    Section("Permissions") {
                        LabeledContent("Accessibility") {
                            if app.accessibilityGranted {
                                Text("Granted").foregroundStyle(.secondary)
                            } else {
                                Button("Set Up Access…", action: app.requestAccessibility)
                            }
                        }
                        LabeledContent("Microphone") {
                            Button(microphoneText, action: app.requestMicrophone)
                                .disabled(AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined)
                        }
                        Button("Open Privacy & Security") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        Button("Refresh Permissions", action: app.refresh)
                    }
                    Section("Local data") {
                        Toggle("Save transcription history on this Mac", isOn: $app.preferences.history)
                    }
                    Section("Google Gemini") {
                        Text("Dictation sends your recorded audio to Google. Google handles requests according to your project’s terms and billing tier.")
                            .font(.callout).foregroundStyle(.secondary)
                        Link("Gemini API Data Terms", destination: URL(string: "https://ai.google.dev/gemini-api/terms#data-use")!)
                    }
                case .about:
                    Section {
                        HStack(spacing: 14) {
                            AppLogoView(size: 56)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("SpeakFree").font(.system(.title3, weight: .semibold))
                                Text("Voice dictation with Gemini").foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                        LabeledContent("Version", value: AppPaths.version)
                        LabeledContent("Application license", value: "MIT")
                    }
                case .history: EmptyView()
                }
            }
            .formStyle(.grouped)
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Toggle("Save transcription history", isOn: $app.preferences.history)
                Spacer()
                Button("Clear History…") { app.confirmHistory = true }.disabled(app.history.isEmpty)
            }
            .padding(18)
            Divider()
            if app.history.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 28)).foregroundStyle(.secondary)
                    Text("No transcriptions saved").font(.headline)
                    Text("New dictation appears here when history is enabled.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(app.history) { item in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                            Text(item.text).textSelection(.enabled)
                        }
                        Spacer()
                        Button("Copy") { DictationController.copy(item.text) }
                    }
                    .padding(.vertical, 5)
                }
            }
        }
    }

    @ViewBuilder private var geminiSettings: some View {
        Section("API Key") {
            Text("SpeakFree sends dictation audio to Google using your API key. The key is stored in macOS Keychain.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LabeledContent("Key status", value: keyStatus)
            HStack {
                Group {
                    if app.showGeminiKey {
                        TextField("Gemini API key", text: $app.geminiKeyDraft)
                    } else {
                        SecureField("Gemini API key", text: $app.geminiKeyDraft)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .privacySensitive()
                Button {
                    app.showGeminiKey.toggle()
                } label: {
                    Image(systemName: app.showGeminiKey ? "eye.slash" : "eye")
                }
                .accessibilityLabel(app.showGeminiKey ? "Hide API key" : "Show API key")
                .help(app.showGeminiKey ? "Hide API key" : "Show API key")
            }
            .disabled(app.stage.active)
            HStack {
                Button("Save Key", action: app.saveGeminiKey)
                    .disabled(app.geminiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if app.keyStatus != .missing {
                    Button("Remove Key", role: .destructive, action: app.removeGeminiKey)
                }
            }
            .disabled(app.stage.active)
            Link("Get an API Key", destination: URL(string: "https://aistudio.google.com/apikey")!)
        }

        Section("Model & Connection") {
            Picker("Gemini model", selection: $app.preferences.geminiModel) {
                ForEach(GeminiModel.allCases, id: \.self) { model in
                    Text(model.name + (model.supports(mode: .clean) ? "" : " · Raw only")).tag(model)
                }
            }
            .disabled(app.stage.active)
            if !app.preferences.geminiModel.supports(mode: app.preferences.output) {
                Text("This model requires Raw transcription in Language & Output.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            LabeledContent("Connection", value: app.connection.label)
            HStack {
                Button("Test Connection", action: app.testGeminiConnection)
                    .disabled(app.keyStatus == .missing || app.connection == .checking)
                if app.connection == .checking {
                    ProgressView().controlSize(.small).accessibilityLabel("Checking Gemini connection")
                }
            }
            Text("The test checks model access without sending audio. Usage limits depend on your project.")
                .font(.caption).foregroundStyle(.secondary)
        }

        Section("Latest Dictation Usage") {
            if let usage = app.lastUsage {
                if let input = usage.inputTokens { LabeledContent("Input tokens", value: input.formatted()) }
                if let output = usage.outputTokens { LabeledContent("Output tokens", value: output.formatted()) }
                if let total = usage.totalTokens { LabeledContent("Total tokens", value: total.formatted()) }
            } else {
                Text("Token counts appear when Gemini reports them.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Link("View Project Usage", destination: URL(string: "https://aistudio.google.com/usage")!)
        }
    }

    private var keyStatus: String {
        switch app.keyStatus {
        case .missing: return "Key required"
        case .saved: return "Saved in Keychain"
        case .needsAccess: return "Review Keychain access"
        }
    }

    private var microphoneText: String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "Granted"
        case .notDetermined: return "Allow Microphone"
        default: return "Review in System Settings"
        }
    }

    private static let languages: [(code: String, name: String)] = [
        ("auto", "Detect automatically"), ("en", "English"), ("hi", "Hindi"),
        ("es", "Spanish"), ("fr", "French"), ("de", "German"), ("it", "Italian"),
        ("pt", "Portuguese"), ("ja", "Japanese"), ("zh", "Chinese"), ("ar", "Arabic")
    ]
}

private struct AppLogoView: View {
    let size: CGFloat

    var body: some View {
        Group {
            if let image = AppLogo.load() {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "waveform")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
