import AppKit
import CoreServices
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let windows = WindowManager()
    private let links = LinkManager()
    private lazy var modules: [any ToolkitModule] = [windows, links]
    private var panel: NSWindow?
    private var statusItem: NSStatusItem?
    private var launchedForLinks = false

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        // Refresh this exact bundle when a local update replaces an older copy.
        // Registering capabilities does not select the default browser.
        LSRegisterURL(Bundle.main.bundleURL as CFURL, true)
        NSApp.setActivationPolicy(.accessory)
        installMenu()
        modules.forEach { $0.start() }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let login = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
        if !launchedForLinks && (!login || !windows.trusted) { showWindow() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        launchedForLinks = true
        let sender = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value
        let source = sender.flatMap { NSRunningApplication(processIdentifier: $0) }
        // Launch Services can relay the event on behalf of the actual source.
        let pid = source?.activationPolicy == .regular ? source?.processIdentifier : nil
        links.receive(urls, from: pid)
    }

    func application(_ application: NSApplication, continue activity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard activity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = activity.webpageURL, WebLink.validated(url.absoluteString) != nil else { return false }
        self.application(application, open: [url])
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        modules.forEach { $0.stop() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func installMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: "Magic Mac Toolkit")
        icon?.isTemplate = true
        item.button?.image = icon
        item.button?.toolTip = "Magic Mac Toolkit"
        let menu = NSMenu()
        menu.delegate = self
        menuNeedsUpdate(menu)
        item.menu = menu
        statusItem = item

        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Cerrar ventana", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Salir de Magic Mac Toolkit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let root = NSMenuItem()
        main.addItem(root)
        root.submenu = appMenu
        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let label = menu.addItem(withTitle: "Ventanas · \(windows.status)", action: nil, keyEquivalent: "")
        label.isEnabled = false
        menu.addItem(.separator())
        add("Abrir Magic Mac Toolkit…", #selector(showWindow), to: menu)
        add("Abrir enlace copiado…", #selector(openCopiedLink), to: menu)
        menu.addItem(.separator())
        add("Guardar posiciones ahora", #selector(capture), to: menu, enabled: windows.ready)
        add("Restaurar posiciones", #selector(restore), to: menu, enabled: windows.ready && !windows.rows.isEmpty)
        add(windows.enabled ? "Pausar gestor" : "Reanudar gestor", #selector(toggle), to: menu)
        menu.addItem(.separator())
        add("Salir de Magic Mac Toolkit", #selector(quit), to: menu, key: "q")
    }

    private func add(_ title: String, _ action: Selector, to menu: NSMenu, enabled: Bool = true, key: String = "") {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = enabled
    }

    @objc private func openCopiedLink() { links.openCopiedLink() }
    @objc private func capture() { windows.capture() }
    @objc private func restore() { windows.restore() }
    @objc private func toggle() { windows.setEnabled(!windows.enabled) }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func showWindow() {
        if panel == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 888, height: 630),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Magic Mac Toolkit"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.isMovableByWindowBackground = true
            window.contentMinSize = NSSize(width: 760, height: 540)
            let content = ToolkitView(modules: modules, manager: windows)
            window.contentView = NSHostingView(rootView: content)
            window.center()
            window.setFrameAutosaveName("MagicMacToolkit.Main")
            panel = window
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }
}
