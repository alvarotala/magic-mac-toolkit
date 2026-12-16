import CoreGraphics
import XCTest
@testable import MagicMacToolkit

final class LinkClickMonitorTests: XCTestCase {
    private let link = URL(string: "https://example.org/article?q=42#section")!

    @MainActor
    func testDefaultLeavesCommandClickAlone() {
        let monitor = LinkClickMonitor()
        XCTAssertEqual(monitor.modifier, .option)
        XCTAssertFalse(monitor.isRunning)
        XCTAssertFalse(monitor.modifier.matches(.maskCommand))
        monitor.stop()
        XCTAssertFalse(monitor.isRunning)
    }

    func testExactShortcutsIgnoreCapsLockAndDeviceFlags() {
        let combinations: [(LinkModifier, CGEventFlags)] = [
            (.option, .maskAlternate), (.command, .maskCommand),
            (.controlOption, [.maskAlternate, .maskControl]), (.commandShift, [.maskShift, .maskCommand])
        ]
        for (choice, flags) in combinations {
            XCTAssertEqual(LinkModifier.allCases.filter { $0.matches(flags) }, [choice])
            XCTAssertTrue(choice.matches(flags.union([.maskAlphaShift, .maskNonCoalesced])))
            XCTAssertFalse(choice.matches(flags.union(.maskSecondaryFn)))
            XCTAssertFalse(choice.matches([]))
        }
    }

    func testOrdinaryClicksDoNotInspectAccessibility() {
        var filter = LinkClickFilter()
        for flags: CGEventFlags in [[], .maskCommand, [.maskAlternate, .maskShift]] {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                let decision = filter.handle(type, number: 1, flags: flags, modifier: .option) {
                    XCTFail("Unexpected hit test")
                    return self.link
                }
                XCTAssertEqual(decision, .pass)
            }
        }
    }

    func testMissingOrUnresponsiveLinkPassesBothEvents() {
        var filter = LinkClickFilter()
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            XCTAssertEqual(filter.handle(type, number: 1, flags: .maskAlternate, modifier: .option) { nil }, .pass)
        }
    }

    func testOnlyMatchingMouseUpPresentsOnceEvenIfOptionWasReleased() {
        var filter = LinkClickFilter()
        XCTAssertEqual(filter.handle(.leftMouseDown, number: 42, flags: .maskAlternate,
                                     modifier: .option) { link }, .consume)
        XCTAssertEqual(filter.handle(.leftMouseUp, number: 43, flags: [], modifier: .option) { nil }, .pass)
        XCTAssertEqual(filter.handle(.leftMouseUp, number: 42, flags: [], modifier: .option) { nil }, .present(link))
        XCTAssertEqual(filter.handle(.leftMouseUp, number: 42, flags: [], modifier: .option) { nil }, .pass)
    }

    func testDisabledTapOrNewPressClearsInterruptedClick() {
        for interruption in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput, .leftMouseDown] {
            var filter = LinkClickFilter()
            XCTAssertEqual(filter.handle(.leftMouseDown, number: 1, flags: .maskAlternate,
                                         modifier: .option) { link }, .consume)
            XCTAssertEqual(filter.handle(interruption, number: 2, flags: [], modifier: .option) { nil }, .pass)
            XCTAssertEqual(filter.handle(.leftMouseUp, number: 1, flags: [], modifier: .option) { nil }, .pass)
        }
    }

    func testOnlyAnExplicitWebLinkCanConsumeAClick() {
        XCTAssertEqual(LinkHitTest.explicitLink(role: "AXLink", url: link as NSURL), link)
        XCTAssertEqual(LinkHitTest.explicitLink(role: "AXLink", url: link.absoluteString), link)
        for invalid in ["mailto:test@example.org", "file:///tmp/a", "javascript:void(0)", "https://"] {
            XCTAssertNil(LinkHitTest.explicitLink(role: "AXLink", url: invalid))
        }
        func unexpectedRead() -> URL {
            XCTFail("Should not read a page or document URL")
            return link
        }
        for role in ["AXWebArea", "AXDocument", "AXWindow", "AXButton", "AXStaticText", "AXImage", nil] {
            XCTAssertNil(LinkHitTest.explicitLink(role: role, url: unexpectedRead()))
        }
    }
}
