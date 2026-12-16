import XCTest
@testable import MagicMacToolkit

final class BrowserLauncherTests: XCTestCase {
    private let web = URL(string: "https://example.org/a?x=1&y=%F0%9F%8D%8E#part")!
    private let personal = BrowserProfile(id: "Default", name: "Personal")
    private let work = BrowserProfile(id: "Profile 2", name: "Trabajo")

    private func browser(_ profiles: [BrowserProfile], id: String = "org.chromium.Chromium") -> Browser {
        Browser(id: id, name: "Browser", url: URL(fileURLWithPath: "/Applications/Browser.app"), profiles: profiles)
    }

    func testOnlyExplicitWebLinksAreAccepted() {
        for invalid in ["", "example.org", "https://", "localhost", "mailto:person@example.org",
                        "https://user:pass@example.org/", "file:///tmp/document", "javascript:void(0)",
                        "https://good.org/\nopen", "https://a.com https://b.com", "custom://link"] {
            XCTAssertNil(WebLink.validated(invalid), invalid)
        }
        XCTAssertEqual(WebLink.validated("  \(web.absoluteString)\n"), web)
        XCTAssertNotNil(WebLink.validated("http://localhost:8000/path#item"))
        XCTAssertNotNil(WebLink.validated("HTTPS://example.com"))
    }

    func testProfilesAreOneClickChoicesAndLaunchUsesDirectoryNotName() throws {
        let installed = [browser([personal, work]), browser([], id: "com.apple.Safari")]
        let choices = BrowserDestination.choices(in: installed)
        XCTAssertEqual(choices.map(\.profile), [personal, work, nil])
        XCTAssertEqual(Set(choices.map(\.id)).count, 3)
        XCTAssertEqual(try BrowserLauncher.arguments(for: choices[1], link: web, installed: installed),
                       ["--profile-directory=Profile 2", web.absoluteString])
        XCTAssertNil(try BrowserLauncher.arguments(for: choices[2], link: web, installed: installed))
    }

    func testSingleProfileUsesNormalOpenAndNoStaleChoiceIsForwarded() throws {
        let single = browser([personal])
        let choice = try XCTUnwrap(BrowserDestination.choices(in: [single]).first)
        XCTAssertNil(try BrowserLauncher.arguments(for: choice, link: web, installed: [single]))
        XCTAssertThrowsError(try BrowserLauncher.arguments(for: choice, link: web, installed: []))
        XCTAssertThrowsError(try BrowserLauncher.arguments(for: choice, link: URL(fileURLWithPath: "/tmp/a"), installed: [single]))
        let both = browser([personal, work])
        XCTAssertThrowsError(try BrowserLauncher.arguments(for: choice, link: web, installed: [both]))
        let vanished = BrowserDestination(browser: both, profile: work)
        XCTAssertThrowsError(try BrowserLauncher.arguments(for: vanished, link: web, installed: [single]))
    }
}
