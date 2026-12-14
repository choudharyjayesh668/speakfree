import AppKit
import AVFoundation
import Testing
@testable import SpeakFree
@testable import SpeakFreeCore

struct DictationTests {
    @Test func testHoldStartsOnceAndReleaseStops() {
        var state = ShortcutState()
        #expect(state.event(pressed: false, mode: .hold, active: false) == nil)
        #expect(state.event(pressed: true, mode: .hold, active: false) == .start)
        #expect(state.event(pressed: true, mode: .hold, active: true) == nil)
        #expect(state.event(pressed: false, mode: .hold, active: true) == .stop)
    }

    @Test func testToggleIgnoresReleasesAndRepeat() {
        var state = ShortcutState()
        #expect(state.event(pressed: true, mode: .toggle, active: false) == .start)
        #expect(state.event(pressed: true, mode: .toggle, active: true) == nil)
        #expect(state.event(pressed: false, mode: .toggle, active: true) == nil)
        #expect(state.event(pressed: true, mode: .toggle, active: true) == .stop)
    }

    @Test func testOnlyFnKeyTriggersRecordingAndIgnoresOtherModifiers() throws {
        #expect(Shortcut.standard == Shortcut(key: 63, modifiers: 0))
        #expect(ShortcutState.isOnlyFnPressed(modifierFlags: NSEvent.ModifierFlags.function.rawValue))
        #expect(ShortcutState.isOnlyFnPressed(modifierFlags: NSEvent.ModifierFlags([.function, .capsLock]).rawValue))
        for disallowed in [NSEvent.ModifierFlags.command, .control, .option, .shift] {
            let combined = NSEvent.ModifierFlags([.function, disallowed]).rawValue
            #expect(!ShortcutState.isOnlyFnPressed(modifierFlags: combined))
            #expect(!ShortcutState.isOnlyFnPressed(modifierFlags: disallowed.rawValue))
        }
        #expect(!ShortcutState.isOnlyFnPressed(modifierFlags: 0))

        let legacyShortcutJSON = #"{"shortcut":{"key":49,"modifiers":4608}}"#
        let decoded = try JSONDecoder().decode(Preferences.self, from: Data(legacyShortcutJSON.utf8))
        #expect(decoded.shortcut == .standard)
    }

    @Test func testSettingsRoundTripAndLegacy010Defaults() throws {
        let namespace = "SpeakFree.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: namespace))
        defer { defaults.removePersistentDomain(forName: namespace) }

        let initial = Preferences.load(defaults)
        #expect(!initial.history)
        #expect(!initial.hideDockIcon)
        #expect(initial.alwaysUseLatinScript)
        #expect(initial.shortcut == .standard)
        #expect(initial.geminiModel == .flashLite)
        #expect(initial.output == .clean)
        #expect(initial.language == "auto")

        var settings = Preferences()
        settings.geminiModel = .flash
        settings.output = .romanized
        settings.dictionary = "github=GitHub"
        settings.hideDockIcon = true
        settings.alwaysUseLatinScript = false
        settings.save(defaults)

        let saved = Preferences.load(defaults)
        #expect(saved.geminiModel == .flash)
        #expect(saved.output == .romanized)
        #expect(saved.dictionary == "github=GitHub")
        #expect(saved.hideDockIcon)
        #expect(!saved.alwaysUseLatinScript)

        // Decode a 0.1.0 preferences payload containing removed local-model keys.
        let legacyJSON = #"{"history":true,"speechModel":"whisper-turbo","aiEditing":true,"preferCPU":true}"#
        let legacy = try JSONDecoder().decode(Preferences.self, from: Data(legacyJSON.utf8))
        #expect(legacy.history)
        #expect(!legacy.hideDockIcon)
        #expect(legacy.alwaysUseLatinScript)
        #expect(legacy.geminiModel == .flashLite)
        #expect(legacy.language == "auto")
    }

    @Test func testVocabularyAndLocalDictionaryPreserveTechnicalTerms() {
        let requiredTerms = [
            "GitHub", "pull request", "React", "Java", "Spring Boot",
            "MongoDB", "npm", "Codex", "SpeakFree", "QuickQuit"
        ]
        for term in requiredTerms {
            #expect(DictationVocabulary.technicalTerms.contains(term))
        }

        let dictionary = "github=GitHub\npull request=pull request\nspring boot=Spring Boot\nquickquit=QuickQuit"
        let input = "Bhai, maine github par pull request aur spring boot plus quickquit push kiya."
        let expected = "Bhai, maine GitHub par pull request aur Spring Boot plus QuickQuit push kiya."
        #expect(DictationVocabulary.applyLocalDictionary(dictionary, to: input) == expected)
        #expect(DictationVocabulary.applyLocalDictionary("गितहब=GitHub", to: "आज गितहब पर कोड है।") == "आज GitHub पर कोड है।")
    }

    @Test func testLatinScriptValidationAndPreservation() {
        #expect(!LatinScript.containsNonLatinLetters("Kaisa hai tu?"))
        #expect(!LatinScript.containsNonLatinLetters("Mañana vamos a revisar."))
        #expect(!LatinScript.containsNonLatinLetters("Bonjour, réunion à 9h."))
        #expect(LatinScript.containsNonLatinLetters("कैसा है तू?"))
        #expect(LatinScript.containsNonLatinLetters("भाई मैंने code push कर दिया है।"))
        #expect(LatinScript.containsNonLatinLetters("Привет мир"))

        // Existing Latin-script languages keep diacritics and punctuation intact.
        #expect(LatinScript.normalize("Mañana vamos a revisar.", enabled: true) == "Mañana vamos a revisar.")
        #expect(LatinScript.normalize("Bonjour, réunion à 9h.", enabled: true) == "Bonjour, réunion à 9h.")

        // Non-Latin output is transliterated without dropping words when enabled.
        for sample in ["कैसा है तू?", "आज क्या कर रहा है?", "भाई मैंने code push कर दिया है।", "Привет мир", "こんにちは"] {
            let normalized = LatinScript.normalize(sample, enabled: true)
            #expect(!LatinScript.containsNonLatinLetters(normalized))
            #expect(normalized.split(whereSeparator: \.isWhitespace).count >= sample.split(whereSeparator: \.isWhitespace).count)
        }
        let hinglish = LatinScript.normalize("भाई मैंने code push कर दिया है।", enabled: true)
        #expect(hinglish.contains("code push"))
        #expect(hinglish.hasSuffix("."))

        // When disabled, original non-Latin scripts are preserved verbatim.
        #expect(LatinScript.normalize("कैसा है तू?", enabled: false) == "कैसा है तू?")
        #expect(LatinScript.normalize("Привет мир", enabled: false) == "Привет мир")
    }

    @Test func testAudioFileLifecycleFLACUploadAndPCMConversion() async throws {
        var files: SessionFiles? = try SessionFiles()
        let root = try #require(files?.root)
        let source = root.appendingPathComponent("fixture.caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let samples = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        samples.frameLength = 48_000
        for channel in 0..<2 {
            for index in 0..<48_000 {
                samples.floatChannelData?[channel][index] = sin(Float(index) * 0.05) * 0.15
            }
        }
        var settings = format.settings
        settings.removeValue(forKey: AVLinearPCMIsNonInterleaved)
        try AVAudioFile(forWriting: source, settings: settings).write(from: samples)

        let flac = try await AudioPreparation.uploadClip(from: source, in: try #require(files))
        #expect(abs(flac.seconds - 1) < 0.01)
        #expect(flac.data.prefix(4) == Data("fLaC".utf8))
        #expect(flac.data.count <= GeminiClient.maximumAudioBytes)

        let pcm = try await AudioPreparation.pcmClip(from: source, in: try #require(files))
        #expect(abs(pcm.seconds - 1) < 0.01)
        #expect(abs(pcm.data.count - 32_000) <= 32)

        files = nil
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func testKeychainValidationRejectsEmptyOrWhitespaceKeys() {
        let keychain = GeminiKeychain()
        for invalid in ["", "   \n ", "abc def", "abc\ndef"] {
            #expect(throws: SpeakFreeError.self) {
                try keychain.save(invalid)
            }
        }
    }

    @MainActor
    @Test func testClipboardRestoresMultipleItemsAndRepresentations() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let first = NSPasteboardItem()
        let second = NSPasteboardItem()
        let utf8 = Data("original".utf8)
        let rtf = Data(#"{\rtf1 original}"#.utf8)
        first.setData(utf8, forType: .string)
        first.setData(rtf, forType: .rtf)
        second.setString("second", forType: .string)
        #expect(board.writeObjects([first, second]))
        let snapshot = TextInsertion.snapshot(board)
        board.clearContents()
        board.setString("temporary", forType: .string)
        TextInsertion.restore(snapshot, to: board)
        #expect(board.pasteboardItems?.count == 2)
        #expect(board.pasteboardItems?.first?.data(forType: .rtf) == rtf)
        #expect(board.pasteboardItems?.last?.string(forType: .string) == "second")

        // Empty clipboard snapshots cleanly without throwing.
        board.clearContents()
        #expect(TextInsertion.snapshot(board).isEmpty)
    }

    @Test func testStagesAllowImmediateDictationAfterInsertionOrError() {
        #expect(!Stage.idle.active)
        #expect(!Stage.inserted.active)
        #expect(!Stage.noTarget.active)
        #expect(!Stage.error.active)
        #expect(Stage.noTarget.title == "No text field selected")
        #expect(Stage.preparing.active)
        #expect(Stage.recording.active)
        #expect(Stage.transcribing.active)
    }

    @Test func testFinderDesktopIsRejectedWhileRenameFieldIsAllowed() {
        for role in [nil, "AXScrollArea", "AXGroup", "AXIcon", "AXList", "AXOutline", "AXWindow"] {
            let desktop = InsertionTargetDescriptor(
                bundleID: "com.apple.finder", hasFocusedWindow: true, role: role,
                isEditableAttribute: false, hasSelectedTextRange: false
            )
            #expect(InsertionTargetPolicy.assess(desktop) == .noEditableTarget)
        }
        let renameField = InsertionTargetDescriptor(
            bundleID: "com.apple.finder", hasFocusedWindow: true, role: "AXTextField",
            isEditableAttribute: true, isSelectedTextSettable: true, hasSelectedTextRange: true
        )
        #expect(InsertionTargetPolicy.assess(renameField) == .valid)
        #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
            bundleID: "com.apple.dock", hasFocusedWindow: true, role: "AXList"
        )) == .noEditableTarget)
    }

    @Test func testSecureAndDisabledFieldsAreRejected() {
        #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
            bundleID: "com.apple.Safari", hasFocusedWindow: true, role: "AXTextField", subrole: "AXSecureTextField"
        )) == .secureField)
        #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
            bundleID: "com.apple.TextEdit", hasFocusedWindow: true, role: "AXTextField", enabled: false
        )) == .noEditableTarget)
    }

    @Test func testSupportedEditorsBrowsersTerminalsAndElectronAppsAreAccepted() {
        // Native Notes & TextEdit
        #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
            bundleID: "com.apple.Notes", hasFocusedWindow: true, role: "AXTextArea"
        )) == .valid)
        #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
            bundleID: "com.apple.Notes", hasFocusedWindow: true, role: "AXOutline"
        )) == .noEditableTarget)

        // Browsers: inputs and custom web editors (e.g. Gemini, ChatGPT) with a focused window
        for browser in ["com.apple.Safari", "com.google.Chrome", "com.brave.Browser"] {
            #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
                bundleID: browser, hasFocusedWindow: true, role: "AXTextField"
            )) == .valid)
            #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
                bundleID: browser, hasFocusedWindow: true, role: "AXGroup", isEditableAttribute: true
            )) == .valid)
            #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
                bundleID: browser, hasFocusedWindow: true, role: "AXWebArea"
            )) == .valid)
            #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
                bundleID: browser, hasFocusedWindow: true, role: nil
            )) == .valid)
            #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
                bundleID: browser, hasFocusedWindow: false, role: "AXWebArea"
            )) == .noEditableTarget)
            #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
                bundleID: browser, hasFocusedWindow: true, role: "AXButton"
            )) == .noEditableTarget)
        }

        // Terminals (native AXTextArea and GPU-rendered terminals without AX child nodes)
        #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
            bundleID: "com.apple.Terminal", hasFocusedWindow: true, role: "AXTextArea"
        )) == .valid)
        #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
            bundleID: "net.kovidgoyal.kitty", hasFocusedWindow: true, role: nil
        )) == .valid)
        #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
            bundleID: "com.apple.Terminal", hasFocusedWindow: false, role: nil
        )) == .noEditableTarget)

        // IDEs, Electron, chat apps, and arbitrary custom editors without hardcoded bundle IDs
        for app in ["com.microsoft.VSCode", "com.jetbrains.intellij", "com.jetbrains.WebStorm",
                    "com.openai.codex", "com.openai.chat", "com.exafunction.windsurf",
                    "com.tinyspeck.slackmacgap", "com.hnc.Discord", "net.whatsapp.WhatsApp",
                    "com.example.CustomEditor"] {
            for role in [nil, "AXGroup", "AXWebArea", "AXScrollArea", "AXWindow"] {
                #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
                    bundleID: app, hasFocusedWindow: true, role: role
                )) == .valid)
            }
            #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
                bundleID: app, hasFocusedWindow: false, role: nil
            )) == .noEditableTarget)
            for nonText in ["AXButton", "AXOutline", "AXToolbar", "AXStaticText"] {
                #expect(InsertionTargetPolicy.assess(InsertionTargetDescriptor(
                    bundleID: app, hasFocusedWindow: true, role: nonText
                )) == .noEditableTarget)
            }
        }
    }

    @Test func testFnKeyHoldAndToggleTransitionsWithFocusState() {
        var state = ShortcutState()
        let fnDown = ShortcutState.isOnlyFnPressed(modifierFlags: NSEvent.ModifierFlags.function.rawValue)
        let fnUp = ShortcutState.isOnlyFnPressed(modifierFlags: 0)
        #expect(state.event(pressed: fnDown, mode: .hold, active: false) == .start)
        #expect(state.event(pressed: fnUp, mode: .hold, active: true) == .stop)
        #expect(state.event(pressed: fnDown, mode: .toggle, active: false) == .start)
        #expect(state.event(pressed: fnUp, mode: .toggle, active: true) == nil)
        #expect(state.event(pressed: fnDown, mode: .toggle, active: true) == .stop)
    }

    @MainActor
    @Test func testMissingFocusRefusesInsertion() async {
        do {
            try await TextInsertion.insert("dictated text", target: nil)
            Issue.record("Insertion must require the original field.")
        } catch {
            #expect(error.localizedDescription.contains("no longer focused"))
        }
    }

    @Test func testSingleInstanceLockIsReleasedAfterExit() throws {
        let files = try SessionFiles()
        var first = InstanceLock(root: files.root)
        #expect(first != nil)
        #expect(InstanceLock(root: files.root) == nil)
        first = nil
        #expect(InstanceLock(root: files.root) != nil)
    }

    @MainActor
    @Test func testMainMenuSupportsStandardEditShortcuts() throws {
        let menu = MainMenu.build()
        let edit = try #require(menu.item(withTitle: "Edit")?.submenu)
        let expected: [(title: String, key: String, action: Selector)] = [
            ("Cut", "x", #selector(NSText.cut(_:))),
            ("Copy", "c", #selector(NSText.copy(_:))),
            ("Paste", "v", #selector(NSText.paste(_:))),
            ("Select All", "a", #selector(NSText.selectAll(_:)))
        ]
        for entry in expected {
            let item = try #require(edit.item(withTitle: entry.title))
            #expect(item.keyEquivalent == entry.key)
            #expect(item.action == entry.action)
        }
    }
}
