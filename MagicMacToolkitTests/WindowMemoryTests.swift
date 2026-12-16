import XCTest
@testable import MagicMacToolkit

private let laptop = Monitor(
    id: "built-in", name: "Mac", frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
    visible: CGRect(x: 0, y: 30, width: 1440, height: 820), builtIn: true
)
private let external = Monitor(
    id: "desk", name: "Display", frame: CGRect(x: -1920, y: -180, width: 1920, height: 1080),
    visible: CGRect(x: -1920, y: -150, width: 1920, height: 1050), builtIn: false
)
private let both = [laptop, external]
private let localFrame = CGRect(x: 20, y: 50, width: 700, height: 450)
private let deskFrame = CGRect(x: -1600, y: -100, width: 800, height: 600)

final class GeometryTests: XCTestCase {
    func testScreensAboveAndBelowPrimaryUseAXCoordinatesInPoints() {
        let above = CGRect(x: -200, y: 900, width: 1024, height: 768)
        let below = CGRect(x: 100, y: -768, width: 1024, height: 768)
        XCTAssertEqual(Monitor.fromCocoa(above, primaryTop: 900).origin, CGPoint(x: -200, y: -768))
        XCTAssertEqual(Monitor.fromCocoa(below, primaryTop: 900).origin, CGPoint(x: 100, y: 900))
    }

    func testLargestOverlapWinsAndMissingOrInvalidFramesAreIgnored() {
        let across = CGRect(x: -120, y: 100, width: 640, height: 400)
        XCTAssertEqual(Monitor.containing(across, in: both), laptop)
        XCTAssertNil(Placement(.zero, monitors: both))
        XCTAssertNil(Placement(deskFrame, monitors: [laptop]))
        XCTAssertNil(Placement(localFrame, monitors: []))
        XCTAssertNil(Placement(deskFrame, monitors: both)?.destination(in: [laptop]))
    }

    func testNewResolutionAndDockPreserveRelativePositionAndMaximizedAxes() throws {
        let area = CGRect(x: 1480, y: 30, width: 1200, height: 800)
        let moved = Monitor(id: external.id, name: external.name, frame: area, visible: area, builtIn: false)
        let centered = CGRect(x: -1360, y: -150, width: 800, height: 1050)
        let placement = try XCTUnwrap(Placement(centered, monitors: both))
        XCTAssertEqual(placement.destination(in: [moved, laptop]),
                       CGRect(x: 1680, y: 30, width: 800, height: 800))
        let large = try XCTUnwrap(Placement(CGRect(x: -1990, y: -170, width: 1750, height: 1020), monitors: both))
        XCTAssertEqual(large.destination(in: [moved]), area)
    }
}

final class WindowMemoryTests: XCTestCase {
    private var memory = WindowMemory()

    private func window(_ frame: CGRect, id: String = "a", app: String = "editor",
                        title: String? = nil, identifier: String? = nil, minimized: Bool = false) -> WindowSample {
        WindowSample(id: id, bundleID: app, appName: app, identifierKey: identifier,
                     titleKey: title, frame: frame, minimized: minimized)
    }

    @discardableResult
    private func scan(_ samples: [WindowSample], _ time: TimeInterval, screens: [Monitor] = both,
                      intent: WindowMemory.Intent = .automatic) -> [WindowMove] {
        memory.reconcile(samples, monitors: screens, intent: intent, now: time,
                         date: Date(timeIntervalSince1970: time))
    }

    func testLateDisplayAfterWakeDoesNotDestroyExternalPlacement() {
        scan([window(deskFrame)], 0)
        XCTAssertTrue(scan([], 1, screens: [], intent: .restore).isEmpty)
        XCTAssertTrue(scan([window(localFrame)], 2, screens: [laptop], intent: .restore).isEmpty)
        XCTAssertEqual(scan([window(localFrame)], 10, screens: [external, laptop], intent: .restore),
                       [WindowMove(id: "a", frame: deskFrame)])
        XCTAssertEqual(memory.records.first?.positions.count, 2)
        XCTAssertEqual(scan([window(deskFrame)], 20, screens: [laptop], intent: .restore),
                       [WindowMove(id: "a", frame: localFrame)])
    }

    func testReopenAfterPersistenceUsesLastManualLocation() throws {
        scan([window(localFrame, title: "old")], 0)
        XCTAssertTrue(scan([window(deskFrame, title: "changed")], 1).isEmpty)
        scan([], 2)
        let bytes = try JSONEncoder().encode(memory.records)
        memory = WindowMemory(records: try JSONDecoder().decode([SavedWindow].self, from: bytes))
        XCTAssertEqual(scan([window(localFrame, id: "b", title: "new")], 3),
                       [WindowMove(id: "b", frame: deskFrame)])
        XCTAssertEqual(memory.records.count, 1)
    }

    func testMatchingReservesStrongMatchesBeforeFallbackAndIsolatesApps() {
        scan([window(deskFrame, title: "doc"), window(localFrame, id: "b", title: "other")], 0)
        memory.resetSession()
        let reopened = [window(deskFrame, id: "c"), window(localFrame, id: "d", title: "doc"),
                        window(localFrame, id: "e", app: "mail", title: "doc")]
        XCTAssertEqual(scan(reopened, 1), [WindowMove(id: "c", frame: localFrame),
                                           WindowMove(id: "d", frame: deskFrame)])
        XCTAssertEqual(Set(memory.bindings.values).count, 3)
    }

    func testDuplicateTitlesMatchIdentifiersAcrossReorderedLaunch() {
        scan([window(localFrame, title: "doc", identifier: "1"),
              window(deskFrame, id: "b", title: "doc", identifier: "2")], 0)
        scan([], 1)
        let reversed = [window(localFrame, id: "x", title: "doc", identifier: "2"),
                        window(deskFrame, id: "y", title: "doc", identifier: "1")]
        XCTAssertEqual(scan(reversed, 2), [WindowMove(id: "x", frame: deskFrame),
                                           WindowMove(id: "y", frame: localFrame)])
    }

    func testMinimizedFrameDoesNotReplaceSavedLocationOrForceUnminimize() {
        scan([window(deskFrame)], 0)
        XCTAssertTrue(scan([window(localFrame, minimized: true)], 1, intent: .restore).isEmpty)
        XCTAssertNil(memory.nextCheck)
        XCTAssertEqual(scan([window(localFrame)], 2), [WindowMove(id: "a", frame: deskFrame)])
    }

    func testWakeVerifiesEvenIfFirstFrameIsCorrectAndStopsAfterSettling() {
        scan([window(deskFrame)], 0)
        XCTAssertTrue(scan([window(deskFrame)], 1, intent: .restore).isEmpty)
        XCTAssertNotNil(memory.nextCheck)
        XCTAssertEqual(scan([window(localFrame)], 2.5), [WindowMove(id: "a", frame: deskFrame)])
        XCTAssertTrue(scan([window(deskFrame.offsetBy(dx: 1, dy: -1))], 4).isEmpty)
        XCTAssertNil(memory.nextCheck)
        XCTAssertEqual(memory.unconfirmedCount, 0)
    }

    func testFailedMoveHasBoundedRetriesAndCannotPoisonSavedPosition() {
        scan([window(deskFrame)], 0)
        let stuck = [window(localFrame)]
        XCTAssertEqual(scan(stuck, 1, intent: .restore).count, 1)
        XCTAssertTrue(scan(stuck, 1.1).isEmpty)
        XCTAssertEqual(scan(stuck, 2.5).count, 1)
        XCTAssertEqual(scan(stuck, 4).count, 1)
        XCTAssertTrue(scan(stuck, 5.5).isEmpty)
        XCTAssertNil(memory.nextCheck)
        XCTAssertEqual(memory.unconfirmedCount, 1)
        XCTAssertTrue(scan(stuck, 30).isEmpty)
        XCTAssertEqual(memory.records.first?.positions.first?.frame, deskFrame)
        let changed = localFrame.offsetBy(dx: 40, dy: 20)
        scan([window(changed)], 31)
        XCTAssertEqual(memory.unconfirmedCount, 0)
        XCTAssertEqual(memory.records.first?.positions.first?.frame, changed)
    }

    func testUserDragCancelsPendingMoveAndTeachesNewPosition() {
        scan([window(deskFrame)], 0)
        scan([window(localFrame)], 1, intent: .restore)
        memory.userMoved("a")
        XCTAssertNil(memory.nextCheck)
        XCTAssertTrue(scan([window(localFrame)], 1.1).isEmpty)
        XCTAssertEqual(memory.records.first?.positions.first?.frame, localFrame)
    }

    func testExplicitCaptureOverridesRestorationAndForgetClearsPendingWork() {
        scan([window(deskFrame)], 0)
        scan([window(localFrame)], 1, intent: .restore)
        XCTAssertTrue(scan([window(localFrame)], 2, intent: .capture).isEmpty)
        XCTAssertNil(memory.nextCheck)
        XCTAssertEqual(scan([window(deskFrame)], 3, intent: .restore), [WindowMove(id: "a", frame: localFrame)])
        memory.forgetAll()
        XCTAssertNil(memory.nextCheck)
        XCTAssertTrue(memory.records.isEmpty)
        XCTAssertTrue(memory.bindings.isEmpty)
        XCTAssertTrue(scan([window(deskFrame)], 4).isEmpty)
    }
}
