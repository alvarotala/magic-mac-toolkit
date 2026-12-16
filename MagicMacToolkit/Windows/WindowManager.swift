import AppKit
import SwiftUI

struct Activity: Identifiable {
    let id = UUID()
    let time = Date()
    let symbol: String
    let text: String
}

struct WindowRow: Identifiable, Equatable {
    enum State { case open, minimized, inactive }
    let id: UUID
    let app: String
    let bundle: String
    let position: Placement
    let state: State
}

@MainActor
final class WindowManager: NSObject, ObservableObject, ToolkitModule {
    let id = "windows"
    let name = "Ventanas"
    let symbol = "macwindow.on.rectangle"
    func makeView() -> AnyView { AnyView(WindowsView(manager: self)) }

    @Published private(set) var enabled: Bool
    @Published private(set) var trusted = false
    @Published private(set) var monitors: [Monitor] = []
    @Published private(set) var rows: [WindowRow] = []
    @Published private(set) var settling = false
    @Published private(set) var activity: [Activity] = []
    @Published private(set) var storageError: String?
    @Published private(set) var failed = 0
    @Published private(set) var feedback: String?

    var running: Bool { enabled && trusted && storageError == nil }
    var ready: Bool { running && !settling && !monitors.isEmpty }
    var status: String {
        if storageError != nil { return "Error al guardar" }
        if !enabled { return "En pausa" }
        if !trusted { return "Falta permiso" }
        if settling { return "Detectando pantallas" }
        return "Activo"
    }

    private let driver = AccessibilityDriver()
    private let store = WindowStore()
    private var memory = WindowMemory()
    private var session = DisplaySession()
    private var polling: Timer?
    private var pending: DispatchWorkItem?
    private var clearFeedback: DispatchWorkItem?
    private var lastFrames: [String: CGRect] = [:]
    private var draggedApps = Set<pid_t>()
    private var scheduledTime: TimeInterval?
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    override init() {
        enabled = UserDefaults.standard.object(forKey: "windows.enabled") as? Bool ?? true
        super.init()
    }

    func start() {
        do { memory = WindowMemory(records: try store.load()) }
        catch { storageError = "No se pudieron leer las posiciones. El archivo original sigue intacto." }
        trusted = driver.trusted
        updateDisplays()
        refreshRows([])
        let workspace = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            workspace.addObserver(self, selector: #selector(sleep), name: event, object: nil)
        }
        for event in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspace.addObserver(self, selector: #selector(wake), name: event, object: nil)
        }
        for event in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                      NSWorkspace.didTerminateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: event, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(check),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
        restartPolling()
        if running { schedule(after: 0.1) }
        log("power", "Gestor de ventanas · \(status)")
    }

    func stop() {
        polling?.invalidate()
        pending?.cancel()
        clearFeedback?.cancel()
        driver.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        UserDefaults.standard.set(value, forKey: "windows.enabled")
        resetTracking()
        log(value ? "play.fill" : "pause.fill", value ? "Gestor reanudado" : "Gestor en pausa")
    }

    func requestAccess() {
        driver.requestPermission()
        openAccessibility()
    }

    func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func restore() { if ready { scan(.restore) } }
    func capture() { if ready { scan(.capture) } }

    func eraseMemory() {
        setEnabled(false)
        do {
            try store.save([])
            memory.forgetAll()
            storageError = nil
            rows.removeAll()
            activity.removeAll()
            log("trash", "Posiciones eliminadas. El gestor quedó en pausa.")
        } catch { storageError = "No se pudieron borrar las posiciones guardadas." }
    }

    private func resetTracking() {
        pending?.cancel()
        pending = nil
        scheduledTime = nil
        driver.stop()
        memory.resetSession()
        failed = 0
        draggedApps.removeAll()
        lastFrames = [:]
        refreshRows([])
        restartPolling()
        if running { schedule(after: 0.3) }
    }

    private func restartPolling() {
        polling?.invalidate()
        // Some apps implement only a subset of AX notifications.
        let timer = Timer(timeInterval: trusted ? 8 : 2, target: self,
                          selector: #selector(check), userInfo: nil, repeats: true)
        timer.tolerance = 0.4
        RunLoop.main.add(timer, forMode: .common)
        polling = timer
    }

    @objc private func check() {
        let permission = driver.trusted
        if permission != trusted {
            trusted = permission
            log("accessibility", permission ? "Accesibilidad habilitada" : "Acceso a Accesibilidad desactivado")
            resetTracking()
        }
        updateDisplays()
        if running && !session.sleeping && pending == nil { schedule(after: 0.25) }
    }

    @objc private func sleep() {
        session.suspend()
        settling = true
        pending?.cancel()
        pending = nil
    }

    @objc private func wake() {
        session.resume(at: uptime)
        settling = true
        updateDisplays()
        if running { schedule(after: 3) }
    }

    @objc private func screenChanged() {
        updateDisplays()
        if running && !session.sleeping && session.deadline != nil { schedule(after: 0.2) }
    }

    private func updateDisplays() {
        let displays = MonitorProvider.current()
        guard displays != monitors else { return }
        session.update(displays, at: uptime)
        monitors = displays
        settling = !session.isStable
        let names = displays.map(\.name).joined(separator: ", ")
        if !names.isEmpty { log("display", "Pantallas detectadas · \(names)") }
    }

    @objc private func workspaceChanged(_ notification: Notification) {
        if notification.name == NSWorkspace.didTerminateApplicationNotification,
           let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            driver.forget(app.processIdentifier)
        }
        changed()
    }

    private func changed(moving pid: pid_t? = nil) {
        guard running, !session.sleeping else { return }
        if let pid, NSEvent.pressedMouseButtons & 1 != 0,
           NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
            draggedApps.insert(pid)
        }
        schedule(after: 0.45)
    }

    private func schedule(after delay: TimeInterval) {
        // An app sending continuous AX changes must not starve the wake or retry timer.
        let when = uptime + max(0.05, delay)
        if pending != nil, let scheduledTime, scheduledTime <= when { return }
        pending?.cancel()
        scheduledTime = when
        let task = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.scheduledTime = nil
            self?.scan()
        }
        pending = task
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, delay), execute: task)
    }

    private func scan(_ requested: WindowMemory.Intent? = nil) {
        guard running, !session.sleeping, driver.trusted else { return }
        updateDisplays()
        guard !monitors.isEmpty else { return }
        if NSEvent.pressedMouseButtons & 1 != 0 {
            schedule(after: 0.4)
            return
        }
        guard let automatic = session.nextIntent(at: uptime) else {
            if let deadline = session.deadline { schedule(after: deadline - uptime) }
            return
        }
        if settling { settling = false }
        let intent = requested ?? automatic
        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            driver.observe(app) { [weak self] moved in self?.changed(moving: moved ? pid : nil) }
        }
        let windows = driver.scan()
        let samples = windows.map {
            WindowSample(id: $0.id, bundleID: $0.bundleID, appName: $0.appName,
                         identifierKey: WindowStore.key($0.identifier), titleKey: WindowStore.key($0.title),
                         frame: $0.frame, minimized: $0.minimized)
        }
        if !draggedApps.isEmpty && intent == .automatic {
            for window in windows where draggedApps.contains(window.pid)
                && lastFrames[window.id]?.close(to: window.frame) == false {
                memory.userMoved(window.id)
            }
        }
        draggedApps.removeAll()
        lastFrames = Dictionary(uniqueKeysWithValues: samples.map { ($0.id, $0.frame) })
        let prior = memory.records
        let moves = memory.reconcile(samples, monitors: monitors, intent: intent, now: uptime)
        var accepted = 0
        for move in moves {
            if let window = windows.first(where: { $0.id == move.id }), driver.move(window, to: move.frame) {
                accepted += 1
            }
        }
        if !moves.isEmpty {
            log("arrow.up.left.and.arrow.down.right", "Reubicaciones solicitadas · \(accepted) de \(moves.count)")
        }
        if failed != memory.unconfirmedCount {
            failed = memory.unconfirmedCount
            if failed > 0 { log("exclamationmark.triangle", "Sin confirmar · \(failed)") }
        }
        if prior != memory.records {
            do { try store.save(memory.records) }
            catch {
                storageError = "No se pudieron guardar las posiciones en el disco. Revisá el espacio y los permisos."
                driver.stop()
            }
        }
        refreshRows(samples)
        if requested == .capture && storageError == nil {
            let count = samples.filter { !$0.minimized && Monitor.containing($0.frame, in: monitors) != nil }.count
            showFeedback(count == 1 ? "1 posición guardada" : "\(count) posiciones guardadas")
        } else if requested == .restore {
            showFeedback(moves.isEmpty ? "Sin ventanas para reubicar" : "Restaurando posiciones…")
        }
        if let next = memory.nextCheck { schedule(after: next - uptime) }
    }

    private func refreshRows(_ samples: [WindowSample]) {
        let configuration = Monitor.configuration(monitors)
        let active = Dictionary(uniqueKeysWithValues: samples.compactMap { sample in
            memory.bindings[sample.id].map { ($0, sample.minimized) }
        })
        let updated = memory.records.compactMap { record -> WindowRow? in
            guard let placement = record.position(for: configuration) else { return nil }
            let state: WindowRow.State = active[record.id].map { $0 ? .minimized : .open } ?? .inactive
            return WindowRow(id: record.id, app: record.appName, bundle: record.bundleID,
                             position: placement, state: state)
        }.sorted { $0.app.localizedStandardCompare($1.app) == .orderedAscending }
        if rows != updated { rows = updated }
    }

    private func showFeedback(_ message: String) {
        feedback = message
        log("square.stack", message)
        clearFeedback?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.feedback = nil }
        clearFeedback = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: task)
    }

    private func log(_ symbol: String, _ message: String) {
        activity.insert(Activity(symbol: symbol, text: message), at: 0)
        activity = Array(activity.prefix(60))
    }
}
