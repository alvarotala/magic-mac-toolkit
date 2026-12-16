import AppKit
import UniformTypeIdentifiers

struct Browser: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL
    let profiles: [BrowserProfile]
}

struct BrowserProfile: Identifiable, Equatable {
    /// The Chromium directory key, never the display name.
    let id: String
    let name: String
}

enum BrowserCatalog {
    private static let profileFolders = [
        "com.google.Chrome": "Google/Chrome",
        "com.google.Chrome.beta": "Google/Chrome Beta",
        "com.google.Chrome.dev": "Google/Chrome Dev",
        "com.google.Chrome.canary": "Google/Chrome Canary",
        "com.brave.Browser": "BraveSoftware/Brave-Browser",
        "com.brave.Browser.beta": "BraveSoftware/Brave-Browser-Beta",
        "com.brave.Browser.nightly": "BraveSoftware/Brave-Browser-Nightly",
        "com.microsoft.edgemac": "Microsoft Edge",
        "com.microsoft.edgemac.Beta": "Microsoft Edge Beta",
        "com.microsoft.edgemac.Dev": "Microsoft Edge Dev",
        "com.microsoft.edgemac.Canary": "Microsoft Edge Canary",
        "org.chromium.Chromium": "Chromium",
        "com.vivaldi.Vivaldi": "Vivaldi"
    ]

    @MainActor
    static func discover() -> [Browser] {
        let workspace = NSWorkspace.shared
        func ids(_ urls: [URL]) -> Set<String> {
            Set(urls.compactMap { Bundle(url: $0)?.bundleIdentifier })
        }
        // Query Launch Services locally. No URL is opened or sent to a web server.
        let http = ids(workspace.urlsForApplications(toOpen: URL(string: "http://example.invalid/")!))
        let https = ids(workspace.urlsForApplications(toOpen: URL(string: "https://example.invalid/")!))
        let html = ids(workspace.urlsForApplications(toOpen: .html))
        let candidates = candidateIDs(http: http, https: https, html: html, ownID: Bundle.main.bundleIdentifier)

        return candidates.compactMap { id -> Browser? in
            // Resolve a single installed copy even when Launch Services lists several versions.
            guard let url = workspace.urlForApplication(withBundleIdentifier: id),
                  url.lastPathComponent != "Google Chrome for Testing.app",
                  let bundle = Bundle(url: url), bundle.bundleIdentifier == id,
                  let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path),
                  bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true,
                  bundle.object(forInfoDictionaryKey: "LSUIElement") as? Bool != true else { return nil }
            let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            let profiles = profileFolders[id].map {
                Self.profiles(in: URL.applicationSupportDirectory.appending(path: $0, directoryHint: .isDirectory))
            } ?? []
            return Browser(id: id, name: name, url: url, profiles: profiles)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func candidateIDs(http: Set<String>, https: Set<String>, html: Set<String>, ownID: String?) -> Set<String> {
        // Filter out link handlers and HTML editors. Check common browsers explicitly
        // as well, since some don't register for local HTML files.
        let known = ["com.apple.Safari", "org.mozilla.firefox", "com.google.Chrome", "com.brave.Browser"]
        var result = http.intersection(https).intersection(html.union(profileFolders.keys))
        result.formUnion(known)
        if let ownID { result.remove(ownID) }
        return result
    }

    private struct LocalState: Decodable {
        struct Profile: Decodable {
            let info_cache: [String: Entry]
        }
        struct Entry: Decodable {
            // Explicitly decode only the profile label, never the account fields.
            let name: String?
        }
        let profile: Profile
    }

    static func profiles(in root: URL) -> [BrowserProfile] {
        let state = root.appending(path: "Local State", directoryHint: .notDirectory)
        guard fileType(root) == .typeDirectory, fileType(state) == .typeRegular,
              let data = try? Data(contentsOf: state, options: .mappedIfSafe),
              let settings = try? JSONDecoder().decode(LocalState.self, from: data) else { return [] }

        return settings.profile.info_cache.compactMap { key, entry -> BrowserProfile? in
            // Only standard Chromium directory keys can reach --profile-directory.
            // Exclude guest/system, missing directories, symlinks and path components.
            guard key == "Default" || key.range(of: #"\AProfile [0-9]+\z"#, options: .regularExpression) != nil,
                  fileType(root.appending(path: key, directoryHint: .isDirectory)) == .typeDirectory else { return nil }
            let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return BrowserProfile(id: key, name: name.isEmpty ? key : name)
        }.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    private static func fileType(_ url: URL) -> FileAttributeType? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attributes?[.type] as? FileAttributeType
    }
}
