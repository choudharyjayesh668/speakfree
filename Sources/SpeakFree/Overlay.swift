import AppKit
import SwiftUI

@MainActor
final class RecordingOverlay {
    private var panel: NSPanel?

    func show(_ app: DictationController, preferredFrame: CGRect? = nil) {
        if panel == nil {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 350, height: 88),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.level = .statusBar
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
            window.ignoresMouseEvents = true
            window.isFloatingPanel = true
            window.hidesOnDeactivate = false
            window.contentView = NSHostingView(rootView: OverlayContent(app: app))
            panel = window
        }
        if let panel, let screen = Self.activeScreen(preferredFrame: preferredFrame) {
            if !panel.isVisible || panel.screen != screen {
                let frame = screen.visibleFrame
                panel.setFrameOrigin(NSPoint(x: frame.midX - 175, y: frame.minY + 24))
            }
        }
        panel?.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }

    static func activeScreen(preferredFrame: CGRect? = nil,
                             screens: [NSScreen] = NSScreen.screens,
                             mouseLocation: NSPoint = NSEvent.mouseLocation) -> NSScreen? {
        if let preferredFrame {
            // Accessibility coordinates use top-left global screen origin; convert against primary screen height.
            if let primary = screens.first(where: { $0.frame.origin == .zero }) ?? screens.first {
                let appKitY = primary.frame.maxY - preferredFrame.maxY
                let rect = NSRect(x: preferredFrame.origin.x, y: appKitY,
                                  width: preferredFrame.width, height: preferredFrame.height)
                if let match = screens.max(by: {
                    area($0.frame.intersection(rect)) < area($1.frame.intersection(rect))
                }), !match.frame.intersection(rect).isEmpty {
                    return match
                }
            }
        }
        return screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main ?? screens.first
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        rect.isNull ? 0 : rect.width * rect.height
    }
}

private struct OverlayContent: View {
    @ObservedObject var app: DictationController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var iconColor: Color {
        switch app.stage {
        case .recording: return .red
        case .inserted: return .green
        case .noTarget, .error: return .orange
        default: return .accentColor
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: app.stage.icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 31)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(app.stage.title).font(.system(.subheadline, weight: .semibold))
                if let message = app.overlayMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                } else if app.stage == .recording {
                    Text(Duration.seconds(Int(app.elapsed)).formatted(.time(pattern: .minuteSecond)))
                        .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if app.stage == .recording {
                HStack(spacing: 3) {
                    ForEach(Array(app.levels.enumerated()), id: \.offset) { _, amplitude in
                        Capsule().fill(.red.opacity(0.82))
                            .frame(width: 3, height: 3 + CGFloat(amplitude) * 29)
                    }
                }
                .frame(height: 32)
                .animation(reduceMotion ? nil : .linear(duration: 0.08), value: app.levels)
                .accessibilityHidden(true)
            } else if app.stage == .transcribing || app.stage == .preparing {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .frame(width: 346, height: 80)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.10)))
        .accessibilityElement(children: .combine)
    }
}
