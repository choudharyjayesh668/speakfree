import Foundation

public enum DictationVocabulary {
    public static let technicalTerms = [
        "GitHub", "pull request", "React", "Java", "Spring Boot", "MongoDB",
        "npm", "Codex", "SpeakFree", "QuickQuit"
    ]

    public static func applyLocalDictionary(_ dictionary: String, to text: String) -> String {
        var result = text
        for line in dictionary.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let source = pair.first, !source.isEmpty else { continue }
            let destination = pair.count == 2 ? pair[1] : source
            guard !destination.isEmpty else { continue }
            let pattern = "(?<![\\p{L}\\p{M}\\p{N}_])" + NSRegularExpression.escapedPattern(for: source) + "(?![\\p{L}\\p{M}\\p{N}_])"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            result = regex.stringByReplacingMatches(
                in: result, range: NSRange(result.startIndex..., in: result),
                withTemplate: NSRegularExpression.escapedTemplate(for: destination))
        }
        return result
    }
}

public enum LatinScript {
    private static let nonLatinLetterPattern = try! NSRegularExpression(pattern: "[\\p{L}&&[^\\p{Script=Latin}]]+")
    private static let nonLatinSpanPattern = try! NSRegularExpression(pattern: "[\\p{L}\\p{M}\\p{Nd}&&[^\\p{Script=Latin}0-9]]+")

    public static func containsNonLatinLetters(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return nonLatinLetterPattern.firstMatch(in: text, range: range) != nil
    }

    /// Validates Latin-script output when enabled and transliterates non-Latin spans
    /// in-process without discarding words or making extra API calls.
    public static func normalize(_ text: String, enabled: Bool) -> String {
        guard enabled, containsNonLatinLetters(text) else { return text }
        var result = text
        let matches = nonLatinSpanPattern.matches(in: result, range: NSRange(result.startIndex..., in: result))
        for match in matches.reversed() {
            guard let swiftRange = Range(match.range, in: result) else { continue }
            let span = String(result[swiftRange])
            var latin = span.applyingTransform(.toLatin, reverse: false) ?? span
            latin = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
            latin = latin.replacingOccurrences(of: "'", with: "")
            result.replaceSubrange(swiftRange, with: latin)
        }
        for (source, replacement) in [("।", "."), ("॥", "."), ("。", "."), ("、", ","), ("؟", "?"), ("،", ",")] {
            result = result.replacingOccurrences(of: source, with: replacement)
        }
        result = result.replacingOccurrences(of: " +([.,?!])", with: "$1", options: .regularExpression)
        return result
    }
}

public enum InsertionTargetAssessment: Equatable, Sendable {
    case valid
    case secureField
    case noEditableTarget
}

public struct InsertionTargetDescriptor: Sendable {
    public let bundleID: String?
    public let hasFocusedWindow: Bool
    public let role: String?
    public let subrole: String?
    public let enabled: Bool?
    public let isEditableAttribute: Bool?
    public let isSelectedTextSettable: Bool
    public let isValueSettable: Bool
    public let hasSelectedTextRange: Bool

    public init(
        bundleID: String?,
        hasFocusedWindow: Bool,
        role: String?,
        subrole: String? = nil,
        enabled: Bool? = nil,
        isEditableAttribute: Bool? = nil,
        isSelectedTextSettable: Bool = false,
        isValueSettable: Bool = false,
        hasSelectedTextRange: Bool = false
    ) {
        self.bundleID = bundleID
        self.hasFocusedWindow = hasFocusedWindow
        self.role = role
        self.subrole = subrole
        self.enabled = enabled
        self.isEditableAttribute = isEditableAttribute
        self.isSelectedTextSettable = isSelectedTextSettable
        self.isValueSettable = isValueSettable
        self.hasSelectedTextRange = hasSelectedTextRange
    }
}

public enum InsertionTargetPolicy {
    public static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
        "org.alacritty", "org.wezfurlong.wezterm", "com.mitchellh.ghostty"
    ]

    public static let strictSystemTargets: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.launchpad.launcher",
        "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.loginwindow",
        "com.apple.Preview", "com.apple.Photos"
    ]

    private static let editableRoles: Set<String> = [
        "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"
    ]

    private static let nonTextControlRoles: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenu", "AXMenuItem",
        "AXMenuBar", "AXMenuBarItem", "AXSlider", "AXSwitch", "AXIncrementor", "AXColorWell",
        "AXTab", "AXTabGroup", "AXToolbar", "AXImage", "AXStaticText", "AXLink",
        "AXOutline", "AXRow", "AXTable", "AXList", "AXBrowser", "AXIcon",
        "AXScrollBar", "AXSplitter", "AXDisclosureTriangle"
    ]

    private static let containerOrCustomRoles: Set<String> = [
        "AXGroup", "AXWebArea", "AXScrollArea", "AXLayoutArea", "AXSplitGroup", "AXUnknown", "AXWindow"
    ]

    public static func assess(_ descriptor: InsertionTargetDescriptor) -> InsertionTargetAssessment {
        if descriptor.role == "AXSecureTextField" || descriptor.subrole == "AXSecureTextField" {
            return .secureField
        }
        if descriptor.enabled == false {
            return .noEditableTarget
        }

        if let bundleID = descriptor.bundleID, strictSystemTargets.contains(bundleID) {
            if let role = descriptor.role, editableRoles.contains(role) {
                return .valid
            }
            if descriptor.isEditableAttribute == true || descriptor.isSelectedTextSettable {
                return .valid
            }
            return .noEditableTarget
        }

        if let role = descriptor.role {
            if editableRoles.contains(role) {
                return .valid
            }
            if nonTextControlRoles.contains(role) {
                if descriptor.isEditableAttribute == true || descriptor.isSelectedTextSettable {
                    return .valid
                }
                return .noEditableTarget
            }
            if descriptor.isEditableAttribute == true || descriptor.isSelectedTextSettable
                || descriptor.isValueSettable || descriptor.hasSelectedTextRange {
                return .valid
            }
            if containerOrCustomRoles.contains(role) && descriptor.hasFocusedWindow {
                return .valid
            }
            return .noEditableTarget
        }

        return descriptor.hasFocusedWindow ? .valid : .noEditableTarget
    }
}
