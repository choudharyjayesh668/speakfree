import AppKit
import ApplicationServices

final class AccessibilityPermission {
    private let check: () -> Bool
    private let request: () -> Void
    private let openSettings: () -> Void
    private var requested = false

    init(
        check: @escaping () -> Bool = { AXIsProcessTrusted() },
        request: @escaping () -> Void = {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        },
        openSettings: @escaping () -> Void = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    ) {
        self.check = check
        self.request = request
        self.openSettings = openSettings
    }

    func refresh() -> Bool {
        let granted = check()
        if granted { requested = false }
        return granted
    }

    func beginSetup() -> Bool {
        if refresh() { return true }
        if requested {
            openSettings()
        } else {
            requested = true
            request()
        }
        return false
    }
}
