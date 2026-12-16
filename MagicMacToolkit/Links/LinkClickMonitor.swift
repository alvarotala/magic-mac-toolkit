import AppKit
import ApplicationServices
import os

enum LinkModifier: String, CaseIterable {
    case option, command, controlOption, commandShift

    var label: String {
        switch self {
        case .option: "⌥ Opción"
        case .command: "⌘ Comando"
        case .controlOption: "⌃⌥ Control + Opción"
        case .commandShift: "⇧⌘ Mayúsculas + Comando"
        }
    }

    func matches(_ flags: CGEventFlags) -> Bool {
        let held = flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn])
        switch self {
        case .option: return held == .maskAlternate
        case .command: return held == .maskCommand
        case .controlOption: return held == [.maskControl, .maskAlternate]
        case .commandShift: return held == [.maskCommand, .maskShift]
        }
    }
}

/// The matching up event carries the down event's number, even if the modifier
/// was released first. Wait for it before displaying anything under the cursor.
struct LinkClickFilter {
    enum Decision: Equatable {
        case pass, consume, present(URL)
    }

    private var pending: (number: Int64, url: URL)?

    mutating func handle(_ type: CGEventType, number: Int64, flags: CGEventFlags,
                         modifier: LinkModifier, lookup: () -> URL?) -> Decision {
        switch type {
        case .leftMouseDown:
            pending = nil
            guard modifier.matches(flags), let url = lookup() else { return .pass }
            pending = (number, url)
            return .consume
        case .leftMouseUp:
            guard let click = pending, click.number == number else { return .pass }
            pending = nil
            return .present(click.url)
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            pending = nil
            return .pass
        default: return .pass
        }
    }
}

@MainActor
final class LinkClickMonitor {
    var modifier: LinkModifier = .option {
        didSet { tap?.modifier.withLock { [modifier] in $0 = modifier } }
    }
    private var tap: LinkMouseTap?
    var isRunning: Bool { tap?.isRunning == true }

    func consumeExternalClick(sender: pid_t?) -> Bool {
        tap?.unresolved.withLock { $0.consume(sender: sender, now: ProcessInfo.processInfo.systemUptime) } ?? false
    }

    func start(onLink: @escaping (URL) -> Void) -> Bool {
        stop()
        guard AXIsProcessTrusted() else { return false }
        let newTap = LinkMouseTap(modifier: modifier) { [weak self] sender, url in
            guard self?.tap === sender else { return }
            onLink(url)
        }
        guard newTap.start() else { return false }
        tap = newTap
        return true
    }

    func stop() {
        tap?.stop()
        tap = nil
    }

    deinit { tap?.stop() }
}

/// Run separately so window scans and the app's UI never hold up normal clicks.
/// The port is assigned once, before starting the thread. Only that thread uses the filter.
private final class LinkMouseTap: @unchecked Sendable {
    let unresolved = OSAllocatedUnfairLock(initialState: ExternalClick())
    let modifier: OSAllocatedUnfairLock<LinkModifier>
    private let deliver: @MainActor (LinkMouseTap, URL) -> Void
    private var port: CFMachPort?
    private var filter = LinkClickFilter()

    init(modifier: LinkModifier, deliver: @escaping @MainActor (LinkMouseTap, URL) -> Void) {
        self.modifier = OSAllocatedUnfairLock(initialState: modifier)
        self.deliver = deliver
    }

    var isRunning: Bool {
        guard let port, CFMachPortIsValid(port) else { return false }
        return CGEvent.tapIsEnabled(tap: port)
    }

    func start() -> Bool {
        let mask = (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.leftMouseUp.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<LinkMouseTap>.fromOpaque(context).takeUnretainedValue()
                let consumed = autoreleasepool { tap.consume(type, event) }
                return consumed ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        self.port = port
        guard isRunning else { stop(); return false }
        Thread.detachNewThread { [self] in
            // The thread owns the unretained callback context until the source is removed.
            withExtendedLifetime(self) {
                guard let port = self.port, CFMachPortIsValid(port),
                      let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { stop(); return }
                let loop = CFRunLoopGetCurrent()
                CFRunLoopAddSource(loop, source, .defaultMode)
                while CFMachPortIsValid(port) {
                    if CFRunLoopRunInMode(.defaultMode, 30, false) == .finished { break }
                }
                CFRunLoopRemoveSource(loop, source, .defaultMode)
                stop()
            }
        }
        return true
    }

    func stop() {
        if let port { CFMachPortInvalidate(port) }
    }

    private func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            unresolved.withLock { $0 = ExternalClick() }
            _ = filter.handle(type, number: 0, flags: [], modifier: .option) { nil }
            if type == .tapDisabledByTimeout, let port, CFMachPortIsValid(port) {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            return false
        }
        let shortcut = modifier.withLock { $0 }
        let number = event.getIntegerValueField(.mouseEventNumber)
        let decision = filter.handle(type, number: number, flags: event.flags, modifier: shortcut) {
            LinkHitTest.resolve(at: event.location)
        }
        let target = pid_t(clamping: event.getIntegerValueField(.eventTargetUnixProcessID))
        unresolved.withLock {
            $0.note(type, number: number, target: target,
                    unresolved: decision == .pass && shortcut.matches(event.flags),
                    now: ProcessInfo.processInfo.systemUptime)
        }
        switch decision {
        case .pass: return false
        case .consume: return true
        case .present(let url):
            DispatchQueue.main.async { self.deliver(self, url) }
            return true
        }
    }
}

enum LinkHitTest {
    // Setting an AX timeout on the system-wide element changes the *whole process*.
    // Bound the tap's wait independently, and never queue work behind a stalled app.
    private static let available = DispatchSemaphore(value: 1)

    static func resolve(at point: CGPoint) -> URL? {
        guard available.wait(timeout: .now()) == .success else { return nil }
        let deadline = DispatchTime.now() + .milliseconds(75)
        let done = DispatchSemaphore(value: 0)
        let result = OSAllocatedUnfairLock<URL?>(initialState: nil)
        DispatchQueue.global(qos: .userInteractive).async {
            defer { available.signal(); done.signal() }
            guard let url = lookup(point, deadline: deadline) else { return }
            result.withLock { $0 = url }
        }
        guard done.wait(timeout: deadline) == .success else { return nil }
        return result.withLock { $0 }
    }

    private static func lookup(_ point: CGPoint, deadline: DispatchTime) -> URL? {
        var hit: AXUIElement?
        guard DispatchTime.now() < deadline,
              AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x),
                                               Float(point.y), &hit) == .success,
              let hit else { return nil }
        if let link = standardLink(at: point, hit: hit, deadline: deadline) { return link }
        guard DispatchTime.now() < deadline else { return nil }
        return WhatsAppLink.resolve(hit: hit, point: point, deadline: deadline)
    }

    private static func standardLink(at point: CGPoint, hit: AXUIElement, deadline: DispatchTime) -> URL? {
        var element = hit
        for _ in 0..<6 {
            guard DispatchTime.now() < deadline else { return nil }
            AXUIElementSetMessagingTimeout(element, 0.02)
            guard let role = read(element, kAXRoleAttribute) as? String else { return nil }
            if let link = explicitLink(role: role, url: read(element, kAXURLAttribute)) { return link }
            // Don't follow a document, page, window, control, or application URL.
            guard [kAXStaticTextRole, kAXTextAreaRole, kAXImageRole, kAXGroupRole].contains(role) else {
                return nil
            }
            if role == kAXTextAreaRole || role == kAXStaticTextRole,
               let link = textLink(in: element, at: point) { return link }
            guard let parent = asElement(read(element, kAXParentAttribute)) else { return nil }
            element = parent
        }
        return nil
    }

    private static func read(_ element: AXUIElement, _ key: String, parameter: AXValue? = nil) -> CFTypeRef? {
        var value: CFTypeRef?
        let status: AXError
        if let parameter {
            status = AXUIElementCopyParameterizedAttributeValue(element, key as CFString, parameter, &value)
        } else {
            status = AXUIElementCopyAttributeValue(element, key as CFString, &value)
        }
        return status == .success ? value : nil
    }

    private static func asElement(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func explicitLink(role: String?, url: @autoclosure () -> Any?) -> URL? {
        guard role == NSAccessibility.Role.link.rawValue else { return nil }
        return validatedURL(url())
    }

    private static func validatedURL(_ value: Any?) -> URL? {
        if let url = value as? URL { return WebLink.validated(url.absoluteString) }
        if let string = value as? String { return WebLink.validated(string) }
        return nil
    }

    /// Some native text views expose links only as attributes on individual characters.
    /// Range queries can snap to the nearest character, so verify its actual bounds.
    private static func textLink(in element: AXUIElement, at point: CGPoint) -> URL? {
        var location = point
        var range = CFRange()
        var box = CGRect.zero
        guard let position = AXValueCreate(.cgPoint, &location),
              let span = read(element, kAXRangeForPositionParameterizedAttribute, parameter: position),
              CFGetTypeID(span) == AXValueGetTypeID(),
              AXValueGetValue(span as! AXValue, .cfRange, &range), range.location >= 0, range.length == 1,
              let character = AXValueCreate(.cfRange, &range),
              let bounds = read(element, kAXBoundsForRangeParameterizedAttribute, parameter: character),
              CFGetTypeID(bounds) == AXValueGetTypeID(),
              AXValueGetValue(bounds as! AXValue, .cgRect, &box), box.contains(point),
              let text = read(element, kAXAttributedStringForRangeParameterizedAttribute,
                              parameter: character) as? NSAttributedString, text.length == 1 else { return nil }
        let attributes = text.attributes(at: 0, effectiveRange: nil)
        guard let link = attributes[.accessibilityLink] ?? attributes[.link] else { return nil }
        if let target = asElement(link as CFTypeRef) {
            AXUIElementSetMessagingTimeout(target, 0.02)
            return explicitLink(role: read(target, kAXRoleAttribute) as? String, url: read(target, kAXURLAttribute))
        }
        return validatedURL(link)
    }
}
