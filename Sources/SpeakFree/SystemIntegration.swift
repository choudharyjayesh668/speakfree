import AppKit
import ApplicationServices
import Carbon
import SpeakFreeCore

@MainActor
final class GlobalShortcut {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private let onEvent: (Bool) -> Void

    init(onEvent: @escaping (Bool) -> Void) {
        self.onEvent = onEvent
    }

    func register(_ shortcut: Shortcut = .standard, forceRebind: Bool = false) -> Bool {
        if forceRebind {
            if let globalMonitor { NSEvent.removeMonitor(globalMonitor); self.globalMonitor = nil }
            if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        }
        if globalMonitor != nil && localMonitor != nil { return true }
        if globalMonitor == nil {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                let pressed = ShortcutState.isOnlyFnPressed(modifierFlags: event.modifierFlags.rawValue)
                if Thread.isMainThread {
                    MainActor.assumeIsolated { self?.onEvent(pressed) }
                } else {
                    DispatchQueue.main.async { self?.onEvent(pressed) }
                }
            }
        }
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                let pressed = ShortcutState.isOnlyFnPressed(modifierFlags: event.modifierFlags.rawValue)
                if Thread.isMainThread {
                    MainActor.assumeIsolated { self?.onEvent(pressed) }
                } else {
                    DispatchQueue.main.async { self?.onEvent(pressed) }
                }
                return event
            }
        }
        return globalMonitor != nil && localMonitor != nil
    }

    deinit {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    }
}

enum FocusCaptureResult {
    case ready(FocusTarget)
    case secureField
    case noEditableTarget
}

struct FocusTarget {
    let pid: pid_t
    let element: AXUIElement?
    let selection: CFTypeRef?
    let bundleID: String?
    let windowFrame: CGRect?

    static func capture() -> FocusCaptureResult {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else {
            return .noEditableTarget
        }
        let pid = app.processIdentifier
        let bundleID = app.bundleIdentifier
        enableManualAccessibility(pid: pid)
        let element = focusedElement(pid)
        let windowFrame = focusedWindowFrame(pid)
        let descriptor = describe(bundleID: bundleID, element: element, hasFocusedWindow: windowFrame != nil)

        switch InsertionTargetPolicy.assess(descriptor) {
        case .secureField:
            return .secureField
        case .noEditableTarget:
            return .noEditableTarget
        case .valid:
            let selection = element.flatMap { attribute($0, kAXSelectedTextRangeAttribute) }
            return .ready(FocusTarget(pid: pid, element: element, selection: selection,
                                      bundleID: bundleID, windowFrame: windowFrame))
        }
    }

    func stillFocused() -> Bool {
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.processIdentifier == pid else { return false }
        let current = Self.focusedElement(pid)
        let windowFrame = Self.focusedWindowFrame(pid)
        let descriptor = Self.describe(bundleID: bundleID, element: current, hasFocusedWindow: windowFrame != nil)
        guard InsertionTargetPolicy.assess(descriptor) == .valid else { return false }

        // Enforce strict element identity on Finder/system surfaces and native AppKit text controls.
        let isWebOrCustomElement = current.map {
            Self.attribute($0, "AXDOMIdentifier") != nil || Self.attribute($0, "AXEditable") != nil
        } ?? false
        let isStrictApp = bundleID.map(InsertionTargetPolicy.strictSystemTargets.contains) ?? false
        let isNativeEditableRole = descriptor.role == "AXTextField" || descriptor.role == "AXTextArea"
            || descriptor.role == "AXComboBox" || descriptor.role == "AXSearchField"
        if isStrictApp || (isNativeEditableRole && !isWebOrCustomElement) {
            if let element {
                guard let current, CFEqual(element, current) else { return false }
                if let selection, let range = Self.attribute(current, kAXSelectedTextRangeAttribute),
                   !CFEqual(selection, range) {
                    return false
                }
            }
        }
        return true
    }

    private static func enableManualAccessibility(pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        _ = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    private static func describe(bundleID: String?, element: AXUIElement?, hasFocusedWindow: Bool) -> InsertionTargetDescriptor {
        guard let element else {
            return InsertionTargetDescriptor(bundleID: bundleID, hasFocusedWindow: hasFocusedWindow, role: nil)
        }
        return InsertionTargetDescriptor(
            bundleID: bundleID,
            hasFocusedWindow: hasFocusedWindow,
            role: attribute(element, kAXRoleAttribute) as? String,
            subrole: attribute(element, kAXSubroleAttribute) as? String,
            enabled: attribute(element, kAXEnabledAttribute) as? Bool,
            isEditableAttribute: attribute(element, "AXEditable") as? Bool,
            isSelectedTextSettable: isSettable(element, kAXSelectedTextAttribute),
            isValueSettable: isSettable(element, kAXValueAttribute),
            hasSelectedTextRange: attribute(element, kAXSelectedTextRangeAttribute) != nil
        )
    }

    private static func isSettable(_ element: AXUIElement, _ name: String) -> Bool {
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &writable) == .success && writable.boolValue
    }

    private static func focusedElement(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let value = attribute(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func focusedWindowFrame(_ pid: pid_t) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        for windowAttr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let value = attribute(app, windowAttr), CFGetTypeID(value) == AXUIElementGetTypeID(),
               let frame = windowBounds(value as! AXUIElement) {
                return frame
            }
        }
        if let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] {
            for window in windows {
                if (attribute(window, kAXMinimizedAttribute) as? Bool) == true { continue }
                if let frame = windowBounds(window) { return frame }
            }
        }
        return nil
    }

    private static func windowBounds(_ window: AXUIElement) -> CGRect? {
        guard let posVal = attribute(window, kAXPositionAttribute),
              let sizeVal = attribute(window, kAXSizeAttribute),
              CFGetTypeID(posVal) == AXValueGetTypeID(),
              CFGetTypeID(sizeVal) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }
}

@MainActor
struct TextInsertion {
    static func insert(_ text: String, target: FocusTarget?) async throws {
        guard let target, target.stillFocused() else {
            throw SpeakFreeError.message("The original text field is no longer focused. Copy the last transcript from the menu.")
        }
        if let app = target.bundleID, InsertionTargetPolicy.terminals.contains(app), text.contains(where: \.isNewline) {
            throw SpeakFreeError.message("Review multiline text before pasting into this terminal. Copy it from the SpeakFree menu.")
        }
        try Task.checkCancellation()

        if let element = target.element, shouldTryDirectAccessibility(target: target, element: element) {
            var writable = DarwinBoolean(false)
            let attr = kAXSelectedTextAttribute as CFString
            if AXUIElementIsAttributeSettable(element, attr, &writable) == .success, writable.boolValue {
                let before = textMarker(of: element)
                if AXUIElementSetAttributeValue(element, attr, text as CFString) == .success {
                    let after = textMarker(of: element)
                    if text.isEmpty || (before != nil && after != before) {
                        return
                    }
                }
            }
        }

        let board = NSPasteboard.general
        let previousChange = board.changeCount
        let saved = snapshot(board)
        let source = CGEventSource(stateID: .privateState)
        guard board.changeCount == previousChange, target.stillFocused(),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            throw SpeakFreeError.message("The focus or clipboard changed. Copy the last transcript from the menu.")
        }
        board.clearContents()
        guard board.setString(text, forType: .string) else {
            restore(saved, to: board)
            throw SpeakFreeError.message("Could not stage the text for pasting.")
        }
        let ownChange = board.changeCount
        guard target.stillFocused() else {
            restore(saved, to: board)
            throw SpeakFreeError.message("The original text field is no longer focused. Copy the last transcript from the menu.")
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(350))
        if board.changeCount == ownChange { restore(saved, to: board) }
    }

    private static func shouldTryDirectAccessibility(target: FocusTarget, element: AXUIElement) -> Bool {
        if let app = target.bundleID, InsertionTargetPolicy.terminals.contains(app) {
            return false
        }
        var domID: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXDOMIdentifier" as CFString, &domID) == .success {
            return false
        }
        var editable: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXEditable" as CFString, &editable) == .success {
            return false
        }
        var roleValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue) == .success,
           let role = roleValue as? String {
            return role == "AXTextField" || role == "AXTextArea" || role == "AXComboBox" || role == "AXSearchField"
        }
        return false
    }

    private static func textMarker(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
           let text = value as? String {
            return text
        }
        var count: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &count) == .success,
           let number = count as? NSNumber {
            return "#\(number.intValue)"
        }
        return nil
    }

    static func snapshot(_ board: NSPasteboard) -> [NSPasteboardItem] {
        (board.pasteboardItems ?? []).compactMap { item in
            let copy = NSPasteboardItem()
            var copiedAny = false
            for type in item.types {
                if let data = item.data(forType: type), copy.setData(data, forType: type) {
                    copiedAny = true
                } else if let plist = item.propertyList(forType: type), copy.setPropertyList(plist, forType: type) {
                    copiedAny = true
                }
            }
            return copiedAny ? copy : nil
        }
    }

    static func restore(_ items: [NSPasteboardItem], to board: NSPasteboard) {
        board.clearContents()
        if !items.isEmpty { board.writeObjects(items) }
    }
}

final class InstanceLock {
    private let descriptor: Int32
    init?(root: URL) {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        let fd = open(root.appendingPathComponent("instance.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
        descriptor = fd
    }
    deinit { close(descriptor) }
}
