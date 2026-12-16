import AppKit

struct BrowserDestination: Identifiable, Equatable {
    let browser: Browser
    let profile: BrowserProfile?

    var id: String { browser.id + "/" + (profile?.id ?? "") }

    static func choices(in browsers: [Browser]) -> [BrowserDestination] {
        browsers.flatMap { browser -> [BrowserDestination] in
            guard browser.profiles.count > 1 else { return [BrowserDestination(browser: browser, profile: nil)] }
            return browser.profiles.map { BrowserDestination(browser: browser, profile: $0) }
        }
    }
}

enum BrowserLauncher {
    enum Failure: LocalizedError {
        case invalidLink, unavailable, profileMissing, rejected
        var errorDescription: String? {
            switch self {
            case .invalidLink: return "El enlace no es una dirección web válida."
            case .unavailable: return "Este navegador ya no está disponible."
            case .profileMissing: return "El perfil ya no está disponible. Elegí otro."
            case .rejected: return "El navegador no pudo abrir el enlace en ese perfil."
            }
        }
    }

    /// Re-check the original destination against the current catalog. A removed
    /// profile must never silently open a work link in a personal profile.
    static func arguments(for choice: BrowserDestination, link: URL, installed: [Browser]) throws -> [String]? {
        guard WebLink.validated(link.absoluteString) != nil else { throw Failure.invalidLink }
        guard let browser = installed.first(where: { $0.id == choice.browser.id && $0.url == choice.browser.url })
        else { throw Failure.unavailable }
        guard let profile = choice.profile else {
            guard browser.profiles.count <= 1 else { throw Failure.profileMissing }
            return nil
        }
        guard browser.profiles.contains(profile) else { throw Failure.profileMissing }
        return ["--profile-directory=\(profile.id)", link.absoluteString]
    }

    @MainActor
    static func open(_ link: URL, with choice: BrowserDestination, installed: [Browser]) async throws {
        let browser = choice.browser
        let args = try arguments(for: choice, link: link, installed: installed)
        guard browser.id != Bundle.main.bundleIdentifier,
              let bundle = Bundle(url: browser.url), bundle.bundleIdentifier == browser.id,
              let executable = bundle.executableURL else { throw Failure.unavailable }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.promptsUserIfNeeded = true
        guard let args else {
            _ = try await NSWorkspace.shared.open([link], withApplicationAt: browser.url, configuration: config)
            return
        }

        // Launch Services may ignore launch arguments for a running application.
        // Pass both the URL and the profile in argv, never as a second URL event.
        if NSRunningApplication.runningApplications(withBundleIdentifier: browser.id).isEmpty {
            config.arguments = args
            config.createsNewApplicationInstance = true
            _ = try await NSWorkspace.shared.openApplication(at: browser.url, configuration: config)
        } else {
            let command = Process()
            command.executableURL = executable
            command.arguments = args
            command.standardInput = FileHandle.nullDevice
            command.standardOutput = FileHandle.nullDevice
            command.standardError = FileHandle.nullDevice
            try command.run()
            // A singleton hand-off normally exits immediately. If it became the
            // primary instance instead, don't wait for the browser to close.
            for _ in 0..<12 {
                if !command.isRunning {
                    guard command.terminationStatus == 0 else { throw Failure.rejected }
                    break
                }
                try await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}
