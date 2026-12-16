import AppKit
import SwiftUI

@MainActor
final class LinkManager: NSObject, ToolkitModule, ObservableObject {
    let id = "links"
    let name = "Enlaces"
    let symbol = "link"

    enum Status { case paused, permission, unavailable, active }

    @Published private(set) var enabled: Bool
    @Published private(set) var modifier: LinkModifier
    @Published private(set) var status: Status = .paused
    @Published private(set) var browsers: [Browser] = []

    let systemLinks = SystemLinks()
    private var waiting: [(URL, String?)] = []
    private let monitor = LinkClickMonitor()
    private let accessibility = AccessibilityDriver()
    private var panel: LinkPickerPanel?
    private var permissionTimer: Timer?

    override init() {
        let defaults = UserDefaults.standard
        enabled = defaults.object(forKey: "links.enabled") as? Bool ?? true
        modifier = defaults.string(forKey: "links.modifier").flatMap(LinkModifier.init(rawValue:)) ?? .option
        super.init()
    }

    func makeView() -> AnyView { AnyView(LinksView(manager: self)) }

    func start() {
        systemLinks.rememberCurrentBrowser()
        monitor.modifier = modifier
        refreshCapture()
        NotificationCenter.default.addObserver(self, selector: #selector(activated(_:)),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
        let timer = Timer(timeInterval: 4, target: self, selector: #selector(checkPermission(_:)),
                          userInfo: nil, repeats: true)
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    func stop() {
        monitor.stop()
        permissionTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        waiting.removeAll()
        dismiss()
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        UserDefaults.standard.set(value, forKey: "links.enabled")
        refreshCapture()
    }

    func setModifier(_ value: LinkModifier) {
        modifier = value
        UserDefaults.standard.set(value.rawValue, forKey: "links.modifier")
        monitor.modifier = value
    }

    func requestPermission() {
        accessibility.requestPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func activated(_ notification: Notification) { refreshCapture() }
    @objc private func checkPermission(_ timer: Timer) { refreshCapture() }

    func refreshCapture() {
        let next: Status
        if !enabled {
            monitor.stop()
            next = .paused
        } else if !accessibility.trusted {
            monitor.stop()
            next = .permission
        } else if monitor.isRunning {
            next = .active
        } else {
            let started = monitor.start { [weak self] url in
                guard let self, self.enabled else { return }
                self.enqueue(url)
            }
            next = started ? .active : .unavailable
        }
        if next != status { status = next }
    }

    func reload() {
        systemLinks.refresh()
        let installed = BrowserCatalog.discover()
        if installed != browsers { browsers = installed }
    }

    func receive(_ urls: [URL], from sender: pid_t?) {
        // Snapshot the shortcut before looking up browsers. On a cold launch the
        // tap isn't running yet, so also check the keys that are still held.
        let recent = monitor.consumeExternalClick(sender: sender)
        let held = modifier.matches(CGEventSource.flagsState(.combinedSessionState))
        let links = urls.compactMap { WebLink.validated($0.absoluteString) }
        let documents = urls.filter(WebLink.localDocument)
        guard !links.isEmpty || !documents.isEmpty else { return }
        reload()
        if !documents.isEmpty { forwardDocuments(documents) }
        for link in links {
            if let target = systemLinks.routes.target(for: link, enabled: enabled, shortcut: held || recent,
                                                      browsers: browsers) {
                Task {
                    do { try await systemLinks.forward(link, to: target) }
                    catch { enqueue(link, error: "No se pudo abrir el navegador habitual. Elegí otro destino.") }
                }
            } else {
                enqueue(link)
            }
        }
    }

    private func forwardDocuments(_ files: [URL]) {
        let id = systemLinks.routes.browserID(for: "https")
        guard let browser = browsers.first(where: { $0.id == id }) else {
            showDocumentError()
            return
        }
        Task {
            do {
                for file in files { try await systemLinks.forward(file, to: browser) }
            } catch { showDocumentError() }
        }
    }

    private func showDocumentError() {
        let alert = NSAlert()
        alert.messageText = "No se pudo abrir el documento web"
        alert.informativeText = "Elegí un navegador para el clic normal en Enlaces o usá Abrir con en Finder."
        alert.runModal()
    }

    private func enqueue(_ link: URL, error: String? = nil) {
        if panel == nil { present(link, error: error) }
        else { waiting.append((link, error)) }
    }

    private func showNextLink() {
        guard panel == nil, !waiting.isEmpty else { return }
        let (url, error) = waiting.removeFirst()
        present(url, error: error)
    }

    func openCopiedLink() {
        // Read only on an explicit request. Never monitor the pasteboard.
        let board = NSPasteboard.general
        for type in [NSPasteboard.PasteboardType.URL, .string] {
            if let value = board.string(forType: type), let link = WebLink.validated(value) {
                present(link)
                return
            }
        }
        let alert = NSAlert()
        alert.messageText = "No hay un enlace web copiado"
        alert.informativeText = "Copiá una dirección completa que empiece con https:// o http:// y volvé a intentarlo."
        alert.addButton(withTitle: "Aceptar")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    func example() {
        present(URL(string: "https://example.com/")!)
    }

    private func present(_ url: URL, error: String? = nil) {
        guard let link = WebLink.validated(url.absoluteString) else { return }
        dismiss()
        reload()
        let choices = BrowserDestination.choices(in: browsers)
        let picker = LinkPickerPanel(link: link, choices: choices, error: error)
        picker.didDismiss = { [weak self, weak picker] in
            if self?.panel === picker {
                self?.panel = nil
                DispatchQueue.main.async { [weak self] in self?.showNextLink() }
            }
        }
        picker.didSelect = { [weak self] destination in
            self?.open(link, with: destination)
        }
        panel = picker
        picker.present()
    }

    private func dismiss() {
        panel?.orderOut(nil)
        panel = nil
    }

    private func open(_ link: URL, with destination: BrowserDestination) {
        dismiss()
        reload()
        Task {
            do {
                try await BrowserLauncher.open(link, with: destination, installed: browsers)
            } catch {
                let message = (error as? BrowserLauncher.Failure)?.errorDescription
                    ?? "No se pudo abrir el enlace. Elegí otro navegador o copiá la dirección."
                enqueue(link, error: message)
            }
        }
    }
}
