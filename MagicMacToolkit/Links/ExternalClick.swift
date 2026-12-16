import CoreGraphics
import Foundation

/// An unresolved shortcut can produce a URL event *after* the mouse/key release.
/// Only remember a single gesture, with no coordinates, text or URL.
struct ExternalClick {
    private var pending: (number: Int64, pid: pid_t, time: TimeInterval)?

    mutating func note(_ type: CGEventType, number: Int64, target: pid_t, unresolved: Bool, now: TimeInterval) {
        switch type {
        case .leftMouseDown:
            pending = unresolved ? (number, target, now) : nil
        case .leftMouseUp:
            if var press = pending, press.number == number, now - press.time < 3 {
                press.time = now
                pending = press
            } else {
                pending = nil
            }
        default:
            pending = nil
        }
    }

    mutating func consume(sender: pid_t?, now: TimeInterval) -> Bool {
        defer { pending = nil }
        guard let press = pending, (0...0.9).contains(now - press.time) else { return false }
        if let sender, sender > 0, press.pid > 0, press.pid != sender { return false }
        return true
    }
}
