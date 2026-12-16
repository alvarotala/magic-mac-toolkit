import XCTest
import AppKit
@testable import MagicMacToolkit

final class LinkPickerTests: XCTestCase {
    @MainActor
    func testArrowsWrapAndNumbersCannotOpenMissingChoices() {
        let browser = Browser(id: "example.browser", name: "Example", url: URL(fileURLWithPath: "/Applications/Example.app"),
                              profiles: [BrowserProfile(id: "Default", name: "Trabajo"),
                                         BrowserProfile(id: "Profile 1", name: "Personal")])
        let choices = BrowserDestination.choices(in: [browser])
        let model = LinkPickerModel(link: URL(string: "https://example.com/")!, choices: choices, error: nil)
        var requests = [BrowserDestination]()
        model.choose = { requests.append($0) }
        model.move(-1)
        XCTAssertEqual(model.selected, 1)
        model.select(model.selected)
        model.select(10)
        model.select(-1)
        model.move(1)
        XCTAssertEqual(model.selected, 0)
        XCTAssertEqual(requests, [choices[1]])
    }

    @MainActor
    func testPanelRespondsToKeyboardAndCancelsWithoutOpening() throws {
        let browsers = ["One", "Two"].map {
            Browser(id: $0, name: $0, url: URL(fileURLWithPath: "/Applications/\($0).app"), profiles: [])
        }
        let choices = BrowserDestination.choices(in: browsers)
        let panel = LinkPickerPanel(link: URL(string: "https://example.org")!, choices: choices, error: nil)
        var selected = [BrowserDestination]()
        var dismissed = 0
        panel.didSelect = { selected.append($0) }
        panel.didDismiss = { dismissed += 1 }
        func key(_ key: String, _ code: UInt16) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                        timestamp: 1, windowNumber: 0, context: nil,
                                                        characters: key, charactersIgnoringModifiers: key,
                                                        isARepeat: false, keyCode: code))
            panel.sendEvent(event)
        }
        try key("", 125)
        try key("\r", 36)
        try key("1", 18)
        try key("9", 25)
        try key("", 53)
        XCTAssertEqual(selected, [choices[1], choices[0]])
        XCTAssertEqual(dismissed, 1)
    }
}
