import AppKit
import CoreGraphics
import Foundation

struct RemoteControlPayload: Codable, Sendable {
    let type: String // "mouse", "key", "clipboard"
    let action: String?
    let x: Double?
    let y: Double?
    let pressed: Bool?
    let keyCode: UInt16?
    let text: String?
}

/// Host-side input injection (CGEvent) and bidirectional clipboard synchronizer.
enum InputAndClipboardManager {
    static func handleIncomingControlJSON(_ json: String, targetDisplayID: CGDirectDisplayID?) {
        guard let data = json.data(using: .utf8),
              let payload = try? JSONDecoder().decode(RemoteControlPayload.self, from: data) else {
            return
        }

        switch payload.type {
        case "mouse":
            guard let nx = payload.x, let ny = payload.y else { return }
            let display = targetDisplayID ?? CGMainDisplayID()
            let bounds = CGDisplayBounds(display)
            let point = CGPoint(
                x: bounds.origin.x + nx * bounds.width,
                y: bounds.origin.y + ny * bounds.height
            )
            let action = payload.action ?? "move"
            let pressed = payload.pressed ?? false

            let eventType: CGEventType
            let button: CGMouseButton
            switch (action, pressed) {
            case ("left", true):
                eventType = .leftMouseDown
                button = .left
            case ("left", false):
                eventType = .leftMouseUp
                button = .left
            case ("right", true):
                eventType = .rightMouseDown
                button = .right
            case ("right", false):
                eventType = .rightMouseUp
                button = .right
            default:
                eventType = .mouseMoved
                button = .left
            }

            if let event = CGEvent(mouseEventSource: nil, mouseType: eventType, mouseCursorPosition: point, mouseButton: button) {
                event.post(tap: .cghidEventTap)
            }

        case "key":
            guard let keyCode = payload.keyCode else { return }
            if let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: payload.pressed ?? true) {
                event.post(tap: .cghidEventTap)
            }

        case "clipboard":
            guard let text = payload.text else { return }
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }

        default:
            break
        }
    }
}
