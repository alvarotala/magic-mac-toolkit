import Foundation

/// Never read transient window frames into memory while displays are waking up.
/// Every actual configuration change restarts the quiet period.
struct DisplaySession {
    private(set) var monitors: [Monitor] = []
    private(set) var sleeping = false
    private(set) var deadline: TimeInterval?
    var isStable: Bool { !sleeping && deadline == nil && !monitors.isEmpty }

    mutating func suspend() {
        sleeping = true
        deadline = nil
    }

    mutating func resume(at now: TimeInterval) {
        sleeping = false
        deadline = now + 3
    }

    mutating func update(_ current: [Monitor], at now: TimeInterval) {
        guard monitors != current else { return }
        monitors = current
        guard !sleeping else { return }
        deadline = max(deadline ?? 0, now + 1.8)
    }

    mutating func nextIntent(at now: TimeInterval) -> WindowMemory.Intent? {
        guard !sleeping, !monitors.isEmpty else { return nil }
        guard let deadline else { return .automatic }
        guard now >= deadline else { return nil }
        self.deadline = nil
        return .restore
    }
}
