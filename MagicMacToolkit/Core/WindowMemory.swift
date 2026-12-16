import Foundation

struct WindowSample {
    let id: String
    let bundleID: String
    let appName: String
    let identifierKey: String?
    let titleKey: String?
    let frame: CGRect
    let minimized: Bool
}

struct SavedWindow: Identifiable, Codable, Equatable {
    let id: UUID
    let bundleID: String
    var appName: String
    var identifierKey: String?
    var titleKey: String?
    var positions: [Placement]
    var updatedAt: Date

    func position(for configuration: String) -> Placement? {
        positions.first { $0.configuration == configuration } ?? positions.first
    }

    mutating func learn(_ sample: WindowSample, at placement: Placement, date: Date) {
        let index = positions.firstIndex { $0.configuration == placement.configuration }
        let identifier = sample.identifierKey ?? identifierKey
        let title = sample.titleKey ?? titleKey
        guard index.map({ positions[$0] }) != placement || identifierKey != identifier ||
              titleKey != title || appName != sample.appName else { return }
        if let index { positions.remove(at: index) }
        positions.insert(placement, at: 0)
        positions = Array(positions.prefix(12))
        identifierKey = identifier
        titleKey = title
        appName = sample.appName
        updatedAt = date
    }
}

struct WindowMove: Equatable {
    let id: String
    let frame: CGRect
}

/// Pure state machine. A live AX object owns one slot until it disappears.
/// Each slot has independent placements for different sets of displays.
struct WindowMemory {
    enum Intent { case automatic, restore, capture }

    private struct Restoration {
        let frame: CGRect
        let started: TimeInterval
        var next: TimeInterval
        var attempts = 0
    }

    private(set) var records: [SavedWindow]
    private(set) var bindings: [String: UUID] = [:]
    private var minimized: Set<String> = []
    private var restoring: [String: Restoration] = [:]
    private var unconfirmed: [String: CGRect] = [:]
    var nextCheck: TimeInterval? { restoring.values.map(\.next).min() }
    var unconfirmedCount: Int { unconfirmed.count }

    init(records: [SavedWindow] = []) {
        self.records = records
    }

    mutating func resetSession() {
        bindings.removeAll()
        minimized.removeAll()
        restoring.removeAll()
        unconfirmed.removeAll()
    }

    mutating func forgetAll() {
        resetSession()
        records.removeAll()
    }

    // Resolve strong matches across the whole batch before handing any remaining
    // slots to reopened windows whose title or AX identifier changed.
    private mutating func match(_ samples: [WindowSample], date: Date) {
        let currentIDs = Set(samples.map(\.id))
        bindings = bindings.filter { currentIDs.contains($0.key) }
        var taken = Set(bindings.values)
        let candidates = records.sorted { $0.updatedAt > $1.updatedAt }
        for priority in [3, 2, 1, 0] {
            for sample in samples where bindings[sample.id] == nil {
                let match = candidates.first { record in
                    guard record.bundleID == sample.bundleID, !taken.contains(record.id) else { return false }
                    let title = sample.titleKey != nil && sample.titleKey == record.titleKey
                    let identifier = sample.identifierKey != nil && sample.identifierKey == record.identifierKey
                    return (title ? 2 : 0) + (identifier ? 1 : 0) == priority
                }
                if let match {
                    bindings[sample.id] = match.id
                    taken.insert(match.id)
                }
            }
        }
        for sample in samples where bindings[sample.id] == nil {
            let slot = SavedWindow(id: UUID(), bundleID: sample.bundleID, appName: sample.appName,
                                   identifierKey: sample.identifierKey, titleKey: sample.titleKey,
                                   positions: [], updatedAt: date)
            records.append(slot)
            bindings[sample.id] = slot.id
        }
    }

    mutating func reconcile(_ samples: [WindowSample], monitors: [Monitor], intent: Intent,
                            now: TimeInterval, date: Date = Date()) -> [WindowMove] {
        guard !monitors.isEmpty else { return [] }
        let configuration = Monitor.configuration(monitors)
        let previous = bindings
        match(samples, date: date)
        let indices = Dictionary(uniqueKeysWithValues: records.indices.map { (records[$0].id, $0) })
        var moves: [WindowMove] = []
        restoring = restoring.filter { bindings[$0.key] != nil }
        unconfirmed = unconfirmed.filter { bindings[$0.key] != nil }

        for sample in samples {
            let id = sample.id
            guard let slot = bindings[id], let index = indices[slot] else { continue }
            if sample.minimized {
                restoring[id] = nil
                unconfirmed[id] = nil
                // A minimized AX frame can be stale or point into the Dock.
                continue
            }

            if intent != .automatic || previous[id] == nil || minimized.contains(id) {
                restoring[id] = nil
                unconfirmed[id] = nil
                if intent != .capture,
                   let frame = records[index].position(for: configuration)?.destination(in: monitors) {
                    restoring[id] = Restoration(frame: frame, started: now, next: now)
                }
            }

            if var target = restoring[id] {
                guard now >= target.next else { continue }
                let arrived = sample.frame.close(to: target.frame)
                // Some apps and WindowServer reposition a second time just after launch/wake.
                // Verify the actual result, with bounded retries, before resuming learning.
                if arrived && now - target.started >= 2.4 {
                    restoring[id] = nil
                } else if target.attempts >= 3 || now - target.started > 8 {
                    restoring[id] = nil
                    if !arrived { unconfirmed[id] = sample.frame }
                } else {
                    if !arrived {
                        moves.append(WindowMove(id: id, frame: target.frame))
                        target.attempts += 1
                    }
                    target.next = now + 1.25
                    restoring[id] = target
                }
                continue
            }

            if let rejected = unconfirmed[id], rejected.close(to: sample.frame) { continue }
            unconfirmed[id] = nil
            guard let position = Placement(sample.frame, monitors: monitors) else { continue }
            records[index].learn(sample, at: position, date: date)
        }
        minimized = Set(samples.filter(\.minimized).map(\.id))
        let live = Set(bindings.values)
        records.removeAll { $0.positions.isEmpty && !live.contains($0.id) }
        if records.count > 500 {
            let inactive = records.filter { !live.contains($0.id) }.sorted { $0.updatedAt < $1.updatedAt }
            let expired = Set(inactive.prefix(records.count - 500).map(\.id))
            records.removeAll { expired.contains($0.id) }
        }
        return moves
    }

    /// An explicit drag takes priority over in-flight launch corrections.
    mutating func userMoved(_ id: String) {
        restoring[id] = nil
        unconfirmed[id] = nil
    }
}
