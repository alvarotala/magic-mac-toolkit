import AppKit
@preconcurrency import ApplicationServices

/// A live Accessibility reference. Neither this ID nor the raw title is persisted.
struct LiveWindow {
    let id: String
    let bundleID: String
    let appName: String
    let pid: pid_t
    let identifier: String?
    let title: String?
    let frame: CGRect
    let minimized: Bool
    let element: AXUIElement
}

@MainActor
final class AccessibilityDriver {
    private var observations: [pid_t: WindowObservation] = [:]
    private var identities: [pid_t: [AXUIElement: String]] = [:]
    private let timeout: Float = 0.1

    var trusted: Bool { AXIsProcessTrusted() }

    func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func observe(_ application: NSRunningApplication, onChange: @escaping (Bool) -> Void) {
        let pid = application.processIdentifier
        guard observations[pid] == nil, eligible(application), trusted else { return }
        observations[pid] = WindowObservation(pid: pid, timeout: timeout, onChange: onChange)
    }

    func forget(_ pid: pid_t) {
        observations[pid] = nil
        identities[pid] = nil
    }

    func stop() {
        observations.removeAll()
        identities.removeAll()
    }

    private func eligible(_ application: NSRunningApplication) -> Bool {
        application.activationPolicy == .regular && application.isFinishedLaunching &&
            !application.isTerminated && application.processIdentifier > 0 &&
            application.processIdentifier != ProcessInfo.processInfo.processIdentifier &&
            application.bundleIdentifier != Bundle.main.bundleIdentifier
    }

    /// AX positions use a top-left origin in global display coordinates, in points.
    func scan() -> [LiveWindow] {
        guard trusted else { return [] }
        var windows: [LiveWindow] = []
        for app in NSWorkspace.shared.runningApplications where eligible(app) && !app.isHidden {
            guard let bundleID = app.bundleIdentifier else { continue }
            let pid = app.processIdentifier
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, timeout)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &value) == .success,
                  let elements = value as? [AXUIElement] else { continue }

            // AX elements compare by identity across queries, even when a title changes.
            // Keep a bounded cushion for windows briefly absent during Space changes.
            var ids = identities[pid] ?? [:]
            if ids.count > elements.count + 64 {
                let present = Set(elements)
                ids = ids.filter { present.contains($0.key) }
            }
            var seen = Set<AXUIElement>()
            for element in elements where seen.insert(element).inserted {
                AXUIElementSetMessagingTimeout(element, timeout)
                var values: CFArray?
                let result = AXUIElementCopyMultipleAttributeValues(element, Self.attributes as CFArray, [], &values)
                if result == .cannotComplete { break } // Avoid more timeouts for the same app.
                guard result == .success, let values = values as? [AnyObject],
                      values.count == Self.attributes.count else { continue }
                let attributes = Dictionary(uniqueKeysWithValues: zip(Self.attributes, values))
                guard attributes[kAXRoleAttribute] as? String == kAXWindowRole,
                      attributes[kAXSubroleAttribute] as? String == kAXStandardWindowSubrole,
                      attributes[kAXModalAttribute] as? Bool != true,
                      attributes["AXFullScreen"] as? Bool != true,
                      let frame = frame(from: attributes) else { continue }

                let id = ids[element] ?? UUID().uuidString
                ids[element] = id
                windows.append(LiveWindow(
                    id: id, bundleID: bundleID, appName: app.localizedName ?? bundleID, pid: pid,
                    identifier: attributes[kAXIdentifierAttribute] as? String,
                    title: attributes[kAXTitleAttribute] as? String, frame: frame,
                    minimized: attributes[kAXMinimizedAttribute] as? Bool == true, element: element
                ))
            }
            identities[pid] = ids
        }
        return windows
    }

    private static let attributes = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXModalAttribute, "AXFullScreen",
        kAXMinimizedAttribute, kAXPositionAttribute, kAXSizeAttribute,
        kAXIdentifierAttribute, kAXTitleAttribute
    ]

    private func frame(from attributes: [String: AnyObject]) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = attributes[kAXPositionAttribute], CFGetTypeID(position) == AXValueGetTypeID(),
              let dimensions = attributes[kAXSizeAttribute], CFGetTypeID(dimensions) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(dimensions as! AXValue, .cgSize, &size),
              origin.x.isFinite, origin.y.isFinite, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Never focus, raise, or unminimize the window. Fixed-size windows can still move.
    func move(_ window: LiveWindow, to frame: CGRect) -> Bool {
        guard trusted, !window.minimized, !frame.isEmpty, !frame.isInfinite,
              frame.origin.x.isFinite, frame.origin.y.isFinite,
              frame.width.isFinite, frame.height.isFinite else { return false }
        let element = window.element
        let positionKey = kAXPositionAttribute as CFString
        let sizeKey = kAXSizeAttribute as CFString
        var origin = frame.origin
        var size = frame.size
        var resizable = DarwinBoolean(false)
        guard let position = AXValueCreate(.cgPoint, &origin) else { return false }
        if window.frame.origin != origin,
           AXUIElementSetAttributeValue(element, positionKey, position) != .success { return false }
        guard window.frame.size != size else { return true }
        guard AXUIElementIsAttributeSettable(element, sizeKey, &resizable) == .success,
              resizable.boolValue else { return window.frame.origin != origin }
        guard let dimensions = AXValueCreate(.cgSize, &size),
              AXUIElementSetAttributeValue(element, sizeKey, dimensions) == .success else { return false }
        // Some apps constrain the initial position to fit the old window size.
        return AXUIElementSetAttributeValue(element, positionKey, position) == .success
    }
}

/// Each registration lives exactly as long as the observer's main run loop source.
private final class WindowObservation {
    private let observer: AXObserver
    private let onChange: (Bool) -> Void

    init?(pid: pid_t, timeout: Float, onChange: @escaping (Bool) -> Void) {
        var instance: AXObserver?
        let result = AXObserverCreate(pid, { _, _, name, context in
            guard let context else { return }
            Unmanaged<WindowObservation>.fromOpaque(context).takeUnretainedValue().onChange(
                name as String == kAXWindowMovedNotification || name as String == kAXWindowResizedNotification
            )
        }, &instance)
        guard result == .success, let instance else { return nil }
        self.observer = instance
        self.onChange = onChange

        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        let notifications = [
            kAXWindowCreatedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification,
            kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
            kAXMainWindowChangedNotification
        ]
        var subscribed = false
        for name in notifications {
            let status = AXObserverAddNotification(
                observer, app, name as CFString, Unmanaged.passUnretained(self).toOpaque()
            )
            if status == .cannotComplete { break }
            if status == .success { subscribed = true }
        }
        guard subscribed else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    deinit {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}
