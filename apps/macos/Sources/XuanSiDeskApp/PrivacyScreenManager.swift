import AppKit
import Foundation

/// Privacy Screen (Blackout Mode) evolved from VControlScreen's Apple Silicon overlay strategy.
/// Sets `sharingType = .none` so physical monitors display an opaque black privacy shield while
/// ScreenCaptureKit continues capturing the underlying desktop/virtual display cleanly for the remote controller.
@MainActor
final class PrivacyScreenManager: ObservableObject {
    @Published private(set) var isEnabled: Bool = false
    private var shieldWindows: [NSWindow] = []

    func toggle() {
        if isEnabled {
            disable()
        } else {
            enable()
        }
    }

    func enable() {
        disable()
        for screen in NSScreen.screens {
            let window = NSWindow(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false,
                screen: screen
            )
            window.backgroundColor = .black
            window.isOpaque = true
            window.hasShadow = false
            window.level = .screenSaver
            window.sharingType = .none
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            window.orderFrontRegardless()
            shieldWindows.append(window)
        }
        isEnabled = true
    }

    func disable() {
        shieldWindows.forEach { $0.close() }
        shieldWindows.removeAll()
        isEnabled = false
    }
}
