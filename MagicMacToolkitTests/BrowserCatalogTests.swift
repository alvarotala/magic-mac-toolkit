import XCTest
@testable import MagicMacToolkit

final class BrowserCatalogTests: XCTestCase {
    func testCandidateFilteringExcludesSelfAndNonBrowsers() {
        let ids = BrowserCatalog.candidateIDs(
            http: ["toolkit", "router", "browser", "com.google.Chrome", "com.microsoft.edgemac"],
            https: ["toolkit", "router", "browser", "com.google.Chrome", "com.microsoft.edgemac", "editor"],
            html: ["toolkit", "editor", "browser", "com.google.Chrome"],
            ownID: "toolkit"
        )
        XCTAssertEqual(ids, [
            "browser", "com.apple.Safari", "org.mozilla.firefox",
            "com.brave.Browser", "com.google.Chrome", "com.microsoft.edgemac"
        ])
    }

    func testProfilesKeepDirectoryKeysAndUseOnlyLocalLabels() throws {
        let root = try fixture(directories: ["Default", "Profile 2", "Profile 10"])
        try writeState("""
        {"profile":{"info_cache":{
            "Profile 10":{"name":" ","user_name":"unused"},
            "Profile 2":{"name":"  Pruebas  ","other":123},
            "Default":{"name":"Inicial"}
        }}}
        """, in: root)
        XCTAssertEqual(BrowserCatalog.profiles(in: root), [
            BrowserProfile(id: "Default", name: "Inicial"),
            BrowserProfile(id: "Profile 2", name: "Pruebas"),
            BrowserProfile(id: "Profile 10", name: "Profile 10")
        ])
    }

    func testRejectsUnsafeMissingAndNonUserProfiles() throws {
        let root = try fixture(directories: ["Default", "Guest Profile", "System Profile", "Profile 3"])
        let file = root.appending(path: "Profile 1")
        try Data().write(to: file)
        try FileManager.default.createSymbolicLink(at: root.appending(path: "Profile 2"),
                                                   withDestinationURL: root.appending(path: "Default"))
        try writeState("""
        {"profile":{"info_cache":{
            "../":{}, "Default/../Profile 3":{}, "Guest Profile":{}, "System Profile":{},
            "Profile 1":{}, "Profile 2":{}, "Profile 4":{}, "Profile 3":{"name":"Test"}
        }}}
        """, in: root)
        XCTAssertEqual(BrowserCatalog.profiles(in: root), [BrowserProfile(id: "Profile 3", name: "Test")])
    }

    func testMissingCorruptOrRedirectedStateIsIgnored() throws {
        let root = try fixture(directories: ["Default"])
        XCTAssertTrue(BrowserCatalog.profiles(in: root).isEmpty)
        try writeState("?", in: root)
        XCTAssertTrue(BrowserCatalog.profiles(in: root).isEmpty)
        let state = root.appending(path: "Local State")
        let other = root.appending(path: "other")
        try Data(#"{"profile":{"info_cache":{"Default":{"name":"Test"}}}}"#.utf8).write(to: other)
        try FileManager.default.removeItem(at: state)
        try FileManager.default.createSymbolicLink(at: state, withDestinationURL: other)
        XCTAssertTrue(BrowserCatalog.profiles(in: root).isEmpty)
    }

    private func fixture(directories: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for directory in directories {
            try FileManager.default.createDirectory(at: root.appending(path: directory), withIntermediateDirectories: true)
        }
        return root
    }

    private func writeState(_ json: String, in root: URL) throws {
        try Data(json.utf8).write(to: root.appending(path: "Local State"))
    }
}
