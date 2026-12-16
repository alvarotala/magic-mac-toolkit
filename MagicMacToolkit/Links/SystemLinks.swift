import AppKit

struct LinkRoutes {
    // macOS presents the browser chooser for HTTP. That request can cover HTTPS too.
    static let schemes = ["http", "https"]
    let ownID: String
    var handlers: [String: String]
    var saved: [String: String]

    var intercepted: [String] { Self.schemes.filter { handlers[$0] == ownID } }

    func browserID(for scheme: String) -> String? {
        let current = handlers[scheme]
        let id = current == nil || current == ownID ? saved[scheme] : current
        return id == ownID ? nil : id
    }

    mutating func rememberBrowsers() {
        for scheme in Self.schemes {
            if let handler = handlers[scheme], handler != ownID { saved[scheme] = handler }
        }
    }

    func target(for url: URL, enabled: Bool, shortcut: Bool, browsers: [Browser]) -> Browser? {
        guard !(enabled && shortcut), let scheme = url.scheme?.lowercased(),
              Self.schemes.contains(scheme), let id = browserID(for: scheme) else { return nil }
        return browsers.first { $0.id == id && $0.id != ownID }
    }
}

/// Launch Services is the source of truth. Never request a change on startup.
@MainActor
final class SystemLinks: ObservableObject {
    @Published private(set) var routes: LinkRoutes
    @Published private(set) var changing = false
    @Published private(set) var problem: String?
    private static let key = "links.previousBrowsers"

    private let defaults: UserDefaults
    private let resolve: (String) -> String?
    private let setHandler: (URL, String) async throws -> Void

    init(defaults: UserDefaults = .standard, resolve: @escaping (String) -> String? = { scheme in
        guard let probe = URL(string: "\(scheme)://example.invalid/"),
              let app = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return nil }
        return Bundle(url: app)?.bundleIdentifier
    }, setHandler: @escaping (URL, String) async throws -> Void = { target, scheme in
        try await NSWorkspace.shared.setDefaultApplication(at: target, toOpenURLsWithScheme: scheme)
    }) {
        self.defaults = defaults
        self.resolve = resolve
        self.setHandler = setHandler
        let saved = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        routes = LinkRoutes(ownID: Bundle.main.bundleIdentifier ?? "com.alvaro.MagicMacToolkit",
                            handlers: [:], saved: saved)
    }

    func refresh() {
        var handlers: [String: String] = [:]
        for scheme in LinkRoutes.schemes {
            handlers[scheme] = resolve(scheme)
        }
        if handlers != routes.handlers {
            routes.handlers = handlers
            if !changing { problem = nil }
        }
    }

    /// Remember the normal destination before a manual change in Desktop & Dock.
    func rememberCurrentBrowser() {
        refresh()
        let previous = routes.saved
        routes.rememberBrowsers()
        if previous != routes.saved { defaults.set(routes.saved, forKey: Self.key) }
    }

    func forwarders(in browsers: [Browser]) -> [Browser] {
        LinkRoutes.schemes.compactMap { scheme in
            browsers.first { $0.id == routes.browserID(for: scheme) }
        }
    }

    func choose(_ id: String) {
        guard id != routes.ownID else { return }
        for scheme in routes.intercepted { routes.saved[scheme] = id }
        defaults.set(routes.saved, forKey: Self.key)
        problem = nil
    }

    /// Called only by an explicit settings action. Record both previous handlers
    /// before requesting either scheme, as macOS may update both in a single prompt.
    func change(activate: Bool, browsers: [Browser]) async {
        guard !changing else { return }
        changing = true
        problem = nil
        defer {
            refresh()
            changing = false
        }
        rememberCurrentBrowser()
        if activate {
            guard forwarders(in: browsers).count == LinkRoutes.schemes.count else {
                problem = "Elegí primero un navegador habitual para los enlaces en Ajustes del Sistema."
                return
            }
        }
        for scheme in LinkRoutes.schemes {
            refresh()
            let target: URL
            if activate {
                guard !routes.intercepted.contains(scheme) else { continue }
                target = Bundle.main.bundleURL
            } else {
                guard routes.intercepted.contains(scheme) else { continue }
                guard let browser = browsers.first(where: { $0.id == routes.browserID(for: scheme) }) else {
                    problem = "Seleccioná un navegador disponible para volver a usarlo como predeterminado."
                    return
                }
                target = browser.url
            }
            do {
                try await setHandler(target, scheme)
            } catch {
                refresh()
                // Never prompt for a second scheme if the first was declined.
                if routes.intercepted.contains(scheme) != activate {
                    let detail = error as NSError
                    if detail.code == NSUserCancelledError && detail.domain == NSCocoaErrorDomain {
                        problem = "Se canceló el cambio de navegador."
                    } else {
                        problem = "macOS no confirmó el cambio de \(scheme.uppercased()) (\(detail.domain) \(detail.code)). Revisá Ajustes del Sistema › Escritorio y Dock."
                    }
                    return
                }
            }

            // The async completion can precede the Launch Services cache update.
            // Re-read both schemes before deciding whether a second request is necessary.
            for _ in 0..<8 {
                refresh()
                if routes.intercepted.count == (activate ? LinkRoutes.schemes.count : 0) { return }
                try? await Task.sleep(for: .milliseconds(125))
            }
            refresh()
            guard routes.intercepted.contains(scheme) == activate else { break }
        }
        if routes.intercepted.count != (activate ? LinkRoutes.schemes.count : 0) {
            problem = "El cambio está pendiente. Revisá el navegador predeterminado en Escritorio y Dock."
        }
    }

    /// Send directly to the browser, even when it has several profiles. An
    /// ordinary click must use that browser's normal external-link behavior.
    func forward(_ url: URL, to browser: Browser) async throws {
        guard browser.id != routes.ownID, Bundle(url: browser.url)?.bundleIdentifier == browser.id
        else { throw BrowserLauncher.Failure.unavailable }
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: browser.url, configuration: .init())
    }
}
