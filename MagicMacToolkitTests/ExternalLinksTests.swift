import AppKit
import XCTest
@testable import MagicMacToolkit

final class ExternalLinksTests: XCTestCase {
    private let url = URL(string: "https://example.org/a?token=abc#part")!
    private let toolkit = "com.example.toolkit"
    private let chrome = Browser(id: "com.google.Chrome", name: "Chrome", url: URL(fileURLWithPath: "/Chrome.app"),
                                 profiles: [BrowserProfile(id: "Default", name: "A"),
                                            BrowserProfile(id: "Profile 1", name: "B")])
    private let brave = Browser(id: "com.brave.Browser", name: "Brave", url: URL(fileURLWithPath: "/Brave.app"),
                                profiles: [])

    func testUnresolvedClickSurvivesEarlyOptionReleaseOnce() {
        var click = ExternalClick()
        click.note(.leftMouseDown, number: 12, target: 196, unresolved: true, now: 0)
        click.note(.leftMouseUp, number: 12, target: 196, unresolved: false, now: 0.2)
        XCTAssertTrue(click.consume(sender: 196, now: 0.93))
        XCTAssertFalse(click.consume(sender: 196, now: 0.94))
    }

    func testEventBeforeMouseUpDoesNotCreateASecondShortcut() {
        var click = ExternalClick()
        click.note(.leftMouseDown, number: 12, target: 196, unresolved: true, now: 0)
        XCTAssertTrue(click.consume(sender: nil, now: 0.1))
        click.note(.leftMouseUp, number: 12, target: 196, unresolved: false, now: 0.2)
        XCTAssertFalse(click.consume(sender: 196, now: 0.3))
    }

    func testNewClickUnrelatedAppAndStaleGesturesCannotHijackForwarding() {
        var click = ExternalClick()
        click.note(.leftMouseDown, number: 1, target: 23, unresolved: true, now: 0)
        XCTAssertFalse(click.consume(sender: 24, now: 0.5))
        click.note(.leftMouseDown, number: 2, target: 23, unresolved: true, now: 5)
        XCTAssertFalse(click.consume(sender: 23, now: 6))
        click.note(.leftMouseDown, number: 3, target: 23, unresolved: true, now: 10)
        click.note(.leftMouseDown, number: 4, target: 23, unresolved: false, now: 10.2)
        XCTAssertFalse(click.consume(sender: 23, now: 10.3))
        click.note(.leftMouseDown, number: 5, target: 23, unresolved: false, now: 11)
        XCTAssertFalse(click.consume(sender: 23, now: 11.1))
    }

    func testNormalClicksRespectPreviousBrowserBySchemeAndPausedMode() {
        var routes = LinkRoutes(ownID: toolkit, handlers: ["https": chrome.id, "http": brave.id], saved: [:])
        routes.rememberBrowsers()
        routes.handlers = ["https": toolkit, "http": toolkit]
        routes.rememberBrowsers()
        XCTAssertEqual(routes.saved, ["https": chrome.id, "http": brave.id])
        let all = [brave, chrome]
        XCTAssertEqual(routes.target(for: url, enabled: true, shortcut: false, browsers: all), chrome)
        XCTAssertEqual(routes.target(for: url, enabled: false, shortcut: true, browsers: all), chrome)
        XCTAssertNil(routes.target(for: url, enabled: true, shortcut: true, browsers: all))
        let insecure = URL(string: "http://example.org")!
        XCTAssertEqual(routes.target(for: insecure, enabled: true, shortcut: false, browsers: all), brave)
    }

    func testUnknownDestinationAndSelfNeverForwardToArbitraryBrowser() {
        var routes = LinkRoutes(ownID: toolkit, handlers: ["https": toolkit], saved: ["https": toolkit])
        XCTAssertNil(routes.browserID(for: "https"))
        XCTAssertNil(routes.target(for: url, enabled: true, shortcut: false, browsers: [brave]))
        routes.saved["https"] = chrome.id
        XCTAssertNil(routes.target(for: url, enabled: true, shortcut: false, browsers: [brave]))
        XCTAssertNil(routes.target(for: URL(fileURLWithPath: "/tmp/file"), enabled: true, shortcut: false, browsers: [brave]))
    }

    func testCompiledHostAcceptsOnlyWebSchemes() throws {
        let groups = try XCTUnwrap(Bundle.main.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]])
        let schemes = groups.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        XCTAssertEqual(Set(schemes), ["https", "http"])
    }
}

extension ExternalLinksTests {
    @MainActor
    func testOptInPreservesPreviousBrowserAcrossRestartAndRestoresIt() async throws {
        let suite = "test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let own = try XCTUnwrap(Bundle.main.bundleIdentifier)
        var handlers = ["https": brave.id, "http": brave.id]
        var requests = [URL]()
        let resolve: (String) -> String? = { handlers[$0] }
        let change: (URL, String) async throws -> Void = { target, _ in
            // Model macOS changing both associations at once.
            requests.append(target)
            let id = target == Bundle.main.bundleURL ? own : self.brave.id
            handlers = ["https": id, "http": id]
        }
        let system = SystemLinks(defaults: defaults, resolve: resolve, setHandler: change)
        system.refresh()
        XCTAssertTrue(requests.isEmpty)
        await system.change(activate: true, browsers: [brave])
        XCTAssertNil(system.problem)
        XCTAssertEqual(requests, [Bundle.main.bundleURL])
        let restarted = SystemLinks(defaults: defaults, resolve: resolve, setHandler: change)
        restarted.refresh()
        XCTAssertEqual(restarted.routes.browserID(for: "https"), brave.id)
        XCTAssertEqual(restarted.routes.browserID(for: "http"), brave.id)
        await restarted.change(activate: false, browsers: [brave])
        XCTAssertEqual(requests, [Bundle.main.bundleURL, brave.url])
        XCTAssertTrue(restarted.routes.intercepted.isEmpty)
    }

    @MainActor
    func testPartialSystemApprovalRemainsReversible() async throws {
        let suite = "test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let own = try XCTUnwrap(Bundle.main.bundleIdentifier)
        var handlers = ["https": chrome.id, "http": brave.id]
        let system = SystemLinks(defaults: defaults, resolve: { handlers[$0] }) { target, scheme in
            if scheme == "https" { throw CocoaError(.userCancelled) }
            handlers[scheme] = target == Bundle.main.bundleURL ? own : self.brave.id
        }
        await system.change(activate: true, browsers: [brave, chrome])
        XCTAssertEqual(system.routes.intercepted, ["http"])
        XCTAssertNotNil(system.problem)
        await system.change(activate: false, browsers: [brave, chrome])
        XCTAssertEqual(handlers, ["https": chrome.id, "http": brave.id])
        XCTAssertNil(system.problem)
    }
}

extension ExternalLinksTests {
    func testCompiledAppDeclaresWebDocumentsAndBrowsingActivity() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let groups = try XCTUnwrap(info["CFBundleDocumentTypes"] as? [[String: Any]])
        let types = groups.filter { $0["CFBundleTypeRole"] as? String == "Viewer" }
            .flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }
        XCTAssertEqual(Set(types), ["public.html", "public.xhtml"])
        let activities = try XCTUnwrap(info["NSUserActivityTypes"] as? [String])
        XCTAssertTrue(activities.contains(NSUserActivityTypeBrowsingWeb))
    }

    func testDocumentForwardingOnlyAcceptsLocalWebDocuments() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for ext in ["htm", "HTML", "xhtml", "xht", "txt", "app"] {
            let file = root.appending(path: "sample." + ext)
            try Data().write(to: file)
            XCTAssertEqual(WebLink.localDocument(file), !["txt", "app"].contains(ext))
            XCTAssertNil(WebLink.validated(file.absoluteString))
        }
        let directory = root.appending(path: "folder.html")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        XCTAssertFalse(WebLink.localDocument(directory))
        let alias = root.appending(path: "alias.html")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root.appending(path: "sample.txt"))
        XCTAssertFalse(WebLink.localDocument(alias))
        XCTAssertFalse(WebLink.localDocument(URL(string: "file://remote/path.html")!))
        XCTAssertFalse(WebLink.localDocument(url))
    }

    @MainActor
    func testHTTPFirstWaitsForCombinedRegistrationAndSupportsManualChange() async throws {
        let suite = "test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let own = try XCTUnwrap(Bundle.main.bundleIdentifier)
        var calls = [String]()
        var delayedReads = 0
        let system = SystemLinks(defaults: defaults, resolve: { _ in
            if calls.isEmpty { return self.chrome.id }
            delayedReads += 1
            return delayedReads <= 2 ? self.chrome.id : own
        }) { _, scheme in calls.append(scheme) }
        await system.change(activate: true, browsers: [chrome])
        XCTAssertEqual(calls, ["http"])
        XCTAssertEqual(system.routes.intercepted, ["http", "https"])
        XCTAssertNil(system.problem)

        let manual = SystemLinks(defaults: defaults, resolve: { _ in self.brave.id }) { _, _ in XCTFail() }
        manual.rememberCurrentBrowser()
        let afterSwitch = SystemLinks(defaults: defaults, resolve: { _ in own }) { _, _ in XCTFail() }
        afterSwitch.refresh()
        XCTAssertEqual(afterSwitch.routes.target(for: url, enabled: true, shortcut: false, browsers: [chrome, brave]), brave)
    }

    @MainActor
    func testDecliningBrowserPromptDoesNotRequestHTTPS() async throws {
        let suite = "test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var calls = [String]()
        let system = SystemLinks(defaults: defaults, resolve: { _ in self.chrome.id }) { _, scheme in
            calls.append(scheme)
            throw CocoaError(.userCancelled)
        }
        await system.change(activate: true, browsers: [chrome])
        XCTAssertEqual(calls, ["http"])
        XCTAssertTrue(system.routes.intercepted.isEmpty)
        XCTAssertNotNil(system.problem)
    }
}
