import AppKit
import ApplicationServices
import AVFoundation
import Foundation
import ServiceManagement
import SpeakFreeCore

enum AppPaths {
    static let root = URL.applicationSupportDirectory.appending(path: "SpeakFree", directoryHint: .isDirectory)
    static let history = root.appendingPathComponent("history.json")
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.0"
}

private enum AppNotification {
    static let reopen = Notification.Name("org.speakfree.app.reopen")
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private var lock: InstanceLock?
    private var controller: DictationController?
    private var workspaceObserver: NSObjectProtocol?
    private var reopenObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let lock = InstanceLock(root: AppPaths.root) else {
            if !CommandLine.arguments.contains("--background") {
                DistributedNotificationCenter.default().postNotificationName(
                    AppNotification.reopen, object: nil, userInfo: nil, deliverImmediately: true
                )
                let ownPID = ProcessInfo.processInfo.processIdentifier
                if let bundleID = Bundle.main.bundleIdentifier,
                   let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                       .first(where: { $0.processIdentifier != ownPID }) {
                    running.activate()
                }
            }
            NSApp.terminate(nil)
            return
        }
        self.lock = lock
        NSApp.mainMenu = MainMenu.build()
        if let icon = AppLogo.load() { NSApp.applicationIconImage = icon }
        let controller = DictationController()
        self.controller = controller
        NSApp.setActivationPolicy(controller.preferences.hideDockIcon ? .accessory : .regular)
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main
        ) { [weak controller] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == "com.apple.systempreferences" {
                MainActor.assumeIsolated { _ = controller?.refreshAccessibility() }
            }
        }
        reopenObserver = DistributedNotificationCenter.default().addObserver(
            forName: AppNotification.reopen, object: nil, queue: .main
        ) { [weak controller] _ in
            MainActor.assumeIsolated { controller?.showSettings() }
        }
        if controller.keyStatus != .saved { controller.showSettings(.gemini) }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        controller?.refreshAccessibility()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        if let reopenObserver { DistributedNotificationCenter.default().removeObserver(reopenObserver) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.showSettings()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let controller else { return .terminateNow }
        Task {
            await controller.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct SpeakFree {
    @MainActor
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        if let first = args.first, first.hasPrefix("--") {
            do { try await command(args) }
            catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(1)
            }
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(Preferences.load().hideDockIcon ? .accessory : .regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private static func command(_ arguments: [String]) async throws {
        switch arguments.first {
        case "--version": print(AppPaths.version)
        case "--unregister-login":
            try? await SMAppService.mainApp.unregister()
        case "--doctor":
            print("SpeakFree \(AppPaths.version)")
            print("App bundle: \(Bundle.main.bundleURL.path)")
            print("Bundle identifier: \(Bundle.main.bundleIdentifier ?? "unbundled")")
            print("Accessibility (this process): \(AXIsProcessTrusted() ? "granted" : "review in System Settings")")
            print("Microphone: \(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? "granted" : "review in System Settings")")
            switch GeminiKeychain().status() {
            case .saved: print("Gemini API key: found in macOS Keychain")
            case .missing: print("Gemini API key: configure in SpeakFree Settings")
            case .needsAccess: print("Gemini API key: review Keychain access in SpeakFree Settings")
            }
        case "--benchmark-audio":
            try await benchmark(arguments)
        default:
            throw SpeakFreeError.message("Unknown SpeakFree command.")
        }
    }

    private static func benchmark(_ arguments: [String]) async throws {
        guard arguments.count >= 3 else {
            throw SpeakFreeError.message("Supply a benchmark audio file and a Gemini model ID.")
        }
        let source = URL(fileURLWithPath: arguments[1])
        let model = arguments[2]
        let modeName = arguments.dropFirst(3).first { !$0.hasPrefix("--") }
        guard let mode = modeName.map(OutputMode.init(rawValue:)) ?? .some(.raw) else {
            throw SpeakFreeError.message("Choose a valid output mode or omit it for Raw transcription.")
        }
        guard GeminiModel(rawValue: model) != nil || GeminiLiveBenchmark.Model(rawValue: model) != nil else {
            throw SpeakFreeError.message("Choose a supported Gemini model ID.")
        }
        guard let key = try GeminiKeychain().read(allowInteraction: true) else {
            throw SpeakFreeError.message("Save a Gemini API key in SpeakFree Settings before running a benchmark.")
        }
        let files = try SessionFiles()
        let clock = ContinuousClock()
        let started = clock.now
        let seconds: Double
        let text: String
        let finalization: Duration?
        let usage: GeminiUsage?
        let networkStart: ContinuousClock.Instant
        if let liveModel = GeminiLiveBenchmark.Model(rawValue: model) {
            guard mode == .raw else { throw GeminiError.unsupportedMode }
            let clip = try await AudioPreparation.pcmClip(from: source, in: files)
            seconds = clip.seconds
            networkStart = clock.now
            let result = try await GeminiLiveBenchmark.transcribe(pcm16k: clip.data, apiKey: key, model: liveModel)
            text = result.text
            finalization = result.finalizationLatency
            usage = nil
        } else if let batchModel = GeminiModel(rawValue: model) {
            let clip = try await AudioPreparation.uploadClip(from: source, in: files)
            seconds = clip.seconds
            networkStart = clock.now
            let alwaysLatin = Preferences.load().alwaysUseLatinScript
            let result = try await GeminiClient().transcribe(audio: clip.data, mimeType: AudioPreparation.mimeType,
                key: key, model: batchModel, mode: mode, languageHint: "auto", translationLanguage: "English",
                vocabulary: DictationVocabulary.technicalTerms, alwaysUseLatinScript: alwaysLatin)
            text = LatinScript.normalize(result.text, enabled: alwaysLatin)
            finalization = nil
            usage = result.usage
        } else {
            throw SpeakFreeError.message("Choose a supported Gemini model ID.")
        }
        let finished = clock.now
        print(String(format: "model=%@ audio=%.3fs total=%.3fs request=%.3fs", model, seconds,
                     elapsed(started.duration(to: finished)), elapsed(networkStart.duration(to: finished))))
        if let finalization {
            print(String(format: "finalization=%.3fs", elapsed(finalization)))
        }
        if let usage {
            print("inputTokens=\(usage.inputTokens.map(String.init) ?? "unreported") outputTokens=\(usage.outputTokens.map(String.init) ?? "unreported") totalTokens=\(usage.totalTokens.map(String.init) ?? "unreported")")
        }
        if arguments.contains("--print-text") { print(text) }
    }

    private static func elapsed(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

@MainActor
enum MainMenu {
    static func build() -> NSMenu {
        let root = NSMenu()
        root.addItem(menu("SpeakFree", items: [
            NSMenuItem(title: "Quit SpeakFree", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        ]))
        root.addItem(menu("File", items: [
            NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        ]))
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        root.addItem(menu("Edit", items: [
            NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"),
            redo,
            .separator(),
            NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        ]))
        return root
    }

    private static func menu(_ title: String, items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        for entry in items { submenu.addItem(entry) }
        item.submenu = submenu
        return item
    }
}

@MainActor
enum AppLogo {
    static func load() -> NSImage? {
        if let url = Bundle.main.url(forResource: "Logo", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        if let image = Bundle.main.image(forResource: "SpeakFree") {
            return image
        }
        return NSApp.applicationIconImage
    }
}
