import XCTest
@testable import MagicMacToolkit

final class WhatsAppLinkTests: XCTestCase {
    private let url = URL(string: "https://example.org/watch?id=24#details")!

    func testStandaloneURLInAButtonLabelOrDescription() {
        var match = WhatsAppLink.Candidates()
        match.label("Abrir enlace")
        match.label("  " + url.absoluteString + "\n")
        match.label(url.absoluteString)
        XCTAssertEqual(match.result, url)
    }

    func testExplicitTargetWinsOverPreviewTextButNotAnotherTarget() {
        var match = WhatsAppLink.Candidates()
        match.label("https://preview.example.org/")
        match.target(url as NSURL)
        XCTAssertEqual(match.result, url)
        match.target("https://other.example.org/")
        XCTAssertNil(match.result)
    }

    func testConflictingLabelsAndInvalidDestinationsAreRejected() {
        var labels = WhatsAppLink.Candidates()
        labels.label(url.absoluteString)
        labels.label("https://other.example.org/")
        XCTAssertNil(labels.result)
        for target in ["mailto:test@example.org", "file:///tmp/a", "javascript:alert(1)", "https://"] {
            var match = WhatsAppLink.Candidates()
            match.target(target)
            match.label(url.absoluteString)
            XCTAssertNil(match.result)
        }
    }

    func testMultipleLinksUseAXCharacterPositionInUTF16() {
        let text = "👋 Elegí https://first.example.org/ o " + url.absoluteString + " para continuar"
        var match = WhatsAppLink.Candidates()
        match.label(text)
        match.label(text, character: 3)
        XCTAssertNil(match.result)
        let range = (text as NSString).range(of: "watch")
        match.label(text, character: range.location)
        XCTAssertEqual(match.result, url)
    }

    func testNoGuessedSchemeOrUnpositionedSubstring() {
        var match = WhatsAppLink.Candidates()
        match.label("www.example.org", character: 5)
        match.label("Visitar " + url.absoluteString)
        match.label("https://first.example.org/ " + url.absoluteString)
        XCTAssertNil(match.result)
    }

    func testOnlyClickedPreviewNodesAreEligible() {
        let point = CGPoint(x: -160, y: 50)
        let preview = CGRect(x: -300, y: 10, width: 240, height: 100)
        let neighbor = preview.offsetBy(dx: 0, dy: 120)
        for role in ["AXLink", "AXButton", "AXStaticText", "AXTextArea", "AXGenericElement", "AXGroup"] {
            XCTAssertTrue(WhatsAppLink.accepts(role: role, frame: preview, point: point, direct: false))
            XCTAssertFalse(WhatsAppLink.accepts(role: role, frame: neighbor, point: point, direct: false))
            XCTAssertFalse(WhatsAppLink.accepts(role: role, frame: nil, point: point, direct: false))
        }
        for role in ["AXWindow", "AXList", "AXRow", "AXScrollArea", "AXTextField", "AXWebArea"] {
            XCTAssertFalse(WhatsAppLink.accepts(role: role, frame: preview, point: point, direct: true))
        }
        let pane = CGRect(x: -1280, y: 0, width: 1280, height: 720)
        XCTAssertFalse(WhatsAppLink.accepts(role: "AXGroup", frame: pane, point: point, direct: true))
    }
}
