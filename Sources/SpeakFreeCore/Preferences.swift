import Foundation

public enum RecordingMode: String, Codable, CaseIterable {
    case hold = "Hold to speak"
    case toggle = "Toggle recording"
}

public enum OutputMode: String, Codable, CaseIterable, Sendable {
    case raw = "Raw transcription"
    case clean = "Clean transcription"
    case romanized = "Romanized Hindi / Hinglish"
    case professional = "Professional writing"
    case casual = "Casual writing"
    case translation = "Translation"

}

public struct Shortcut: Codable, Equatable {
    public var key: UInt32
    public var modifiers: UInt32
    public init(key: UInt32, modifiers: UInt32) {
        self.key = key
        self.modifiers = modifiers
    }
    public static let standard = Shortcut(key: 63, modifiers: 0)
}

public struct ShortcutState {
    public enum Action: Equatable { case start, stop }
    private var down = false

    public init() {}

    public static func isOnlyFnPressed(modifierFlags rawFlags: UInt) -> Bool {
        let fnFlag: UInt = 1 << 23          // NSEvent.ModifierFlags.function
        let otherModifierMask: UInt =
            (1 << 17)                       // shift
          | (1 << 18)                       // control
          | (1 << 19)                       // option
          | (1 << 20)                       // command
        return (rawFlags & fnFlag) != 0 && (rawFlags & otherModifierMask) == 0
    }

    public mutating func event(pressed: Bool, mode: RecordingMode, active: Bool) -> Action? {
        guard pressed != down else { return nil }
        down = pressed
        switch (mode, pressed, active) {
        case (_, true, false): return .start
        case (.toggle, true, true), (.hold, false, true): return .stop
        default: return nil
        }
    }
}

public struct Preferences: Codable {
    public var mode: RecordingMode = .hold
    public var shortcut: Shortcut = .standard
    public var microphone = ""
    public var output: OutputMode = .clean
    public var geminiModel: GeminiModel = .flashLite
    public var language = "auto"
    public var translationLanguage = "English"
    public var history = false
    public var dictionary = ""
    public var hideDockIcon = false
    public var alwaysUseLatinScript = true

    public init() {}

    enum Keys: String, CodingKey {
        case mode, shortcut, microphone, output, geminiModel, language, translationLanguage
        case history, dictionary, hideDockIcon, alwaysUseLatinScript
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: Keys.self)
        mode = try c.decodeIfPresent(RecordingMode.self, forKey: .mode) ?? mode
        _ = try? c.decodeIfPresent(Shortcut.self, forKey: .shortcut)
        shortcut = .standard
        microphone = try c.decodeIfPresent(String.self, forKey: .microphone) ?? microphone
        output = try c.decodeIfPresent(OutputMode.self, forKey: .output) ?? output
        geminiModel = (try? c.decodeIfPresent(GeminiModel.self, forKey: .geminiModel)) ?? geminiModel
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? language
        translationLanguage = try c.decodeIfPresent(String.self, forKey: .translationLanguage) ?? translationLanguage
        history = try c.decodeIfPresent(Bool.self, forKey: .history) ?? history
        dictionary = try c.decodeIfPresent(String.self, forKey: .dictionary) ?? dictionary
        hideDockIcon = try c.decodeIfPresent(Bool.self, forKey: .hideDockIcon) ?? hideDockIcon
        alwaysUseLatinScript = try c.decodeIfPresent(Bool.self, forKey: .alwaysUseLatinScript) ?? alwaysUseLatinScript
    }

    public static func load(_ defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: "preferences"),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }

    public func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: "preferences") }
    }
}

public struct HistoryEntry: Codable, Identifiable {
    public var id = UUID()
    public var date = Date()
    public var text: String
    public var language: String

    public init(text: String, language: String) {
        self.text = text
        self.language = language
    }
}
