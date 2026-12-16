import XCTest
@testable import MagicMacToolkit

final class DisplaySessionTests: XCTestCase {
    private let monitor = Monitor(id: "laptop", name: "Mac", frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                  visible: CGRect(x: 0, y: 25, width: 1440, height: 850), builtIn: true)

    func testWakeSuspendsLearningAndResetsTimerOnLateMonitor() {
        var session = DisplaySession()
        let desk = Monitor(id: "screen", name: "Desk", frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
                           visible: CGRect(x: 1440, y: 25, width: 1920, height: 1055), builtIn: false)
        session.update([monitor, desk], at: 0)
        XCTAssertEqual(session.nextIntent(at: 2), .restore)
        XCTAssertTrue(session.isStable)
        session.suspend()
        session.update([monitor], at: 5)
        XCTAssertNil(session.nextIntent(at: 100))
        session.resume(at: 100)
        XCTAssertNil(session.nextIntent(at: 102))
        session.update([monitor, desk], at: 102.7)
        XCTAssertNil(session.nextIntent(at: 103))
        session.update([monitor, desk], at: 104) // Same geometry must not keep postponing restoration.
        XCTAssertEqual(session.nextIntent(at: 104.6), .restore)
        XCTAssertEqual(session.nextIntent(at: 105), .automatic)
    }

    func testNoLearningWithNoDisplaysAndReconnectionRetries() {
        var session = DisplaySession()
        XCTAssertNil(session.nextIntent(at: 1))
        session.update([monitor], at: 2)
        XCTAssertNil(session.nextIntent(at: 2.2))
        XCTAssertEqual(session.nextIntent(at: 4), .restore)
        session.update([], at: 6)
        XCTAssertNil(session.nextIntent(at: 10))
        session.update([monitor], at: 11)
        XCTAssertNil(session.nextIntent(at: 12))
        XCTAssertEqual(session.nextIntent(at: 13), .restore)
    }

    func testLocalStorageRoundTripAndRedaction() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WindowStore(directory: directory)
        XCTAssertEqual(try store.load(), [])
        let title = "Confidential 456"
        let id = "/Users/test/Private"
        let frame = CGRect(x: 0, y: 25, width: 900, height: 800)
        var memory = WindowMemory()
        let sample = WindowSample(id: "live", bundleID: "test", appName: "Editor",
                                  identifierKey: WindowStore.key(id), titleKey: WindowStore.key(title),
                                  frame: frame, minimized: false)
        _ = memory.reconcile([sample], monitors: [monitor], intent: .automatic, now: 1)
        try store.save(memory.records)
        XCTAssertEqual(try store.load(), memory.records)
        let file = directory.appending(path: "positions-v1.json")
        let raw = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(raw.contains(title))
        XCTAssertFalse(raw.contains(id))
        try store.save([])
        XCTAssertEqual(try store.load(), [])
        try Data("broken".utf8).write(to: file)
        XCTAssertThrowsError(try store.load())
    }
}
