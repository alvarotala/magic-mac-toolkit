import AppKit
import ApplicationServices

/// Look for URLs exposed as labels or buttons under the pointer in WhatsApp.
/// Avoid enumerating the conversation or retrieving the contents of adjacent rows.
struct WhatsAppLink {
    private let pid: pid_t
    private let point: CGPoint
    private let deadline: DispatchTime

    static func resolve(hit: AXUIElement, point: CGPoint, deadline: DispatchTime) -> URL? {
        var pid: pid_t = 0
        guard DispatchTime.now() < deadline, AXUIElementGetPid(hit, &pid) == .success,
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "net.whatsapp.WhatsApp"
        else { return nil }
        return WhatsAppLink(pid: pid, point: point, deadline: deadline).resolve(hit)
    }

    /// A real destination takes precedence over a label. Never pick between two
    /// destinations or substitute visible text for a non-web target.
    struct Candidates {
        private var targets = Set<URL>()
        private var visible = Set<URL>()
        private var invalidTarget = false

        var result: URL? {
            let choices = targets.isEmpty ? visible : targets
            return !invalidTarget && choices.count == 1 ? choices.first : nil
        }

        mutating func target(_ value: Any?) {
            guard let raw = (value as? URL)?.absoluteString ?? value as? String, !raw.isEmpty else { return }
            guard let url = WebLink.validated(raw) else { invalidTarget = true; return }
            targets.insert(url)
        }

        mutating func label(_ value: String?, character: Int? = nil) {
            guard let value, value.utf16.count <= 4096 else { return }
            if let url = WebLink.validated(value) {
                visible.insert(url)
                return
            }
            // Read the literal substring. NSDataDetector can infer a scheme for
            // a bare domain, which is not sufficient evidence for interception.
            guard let character, let detector = Self.detector else { return }
            let text = value as NSString
            let range = NSRange(location: 0, length: text.length)
            for match in detector.matches(in: value, range: range) where NSLocationInRange(character, match.range) {
                if let url = WebLink.validated(text.substring(with: match.range)) { visible.insert(url) }
            }
        }

        private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    }

    private struct Node {
        let element: AXUIElement
        let role: String
        let parent: AXUIElement?
    }

    private func resolve(_ hit: AXUIElement) -> URL? {
        guard let root = node(hit, direct: true) else { return nil }
        var candidates = Candidates()
        var current = root
        inspect(current, into: &candidates)

        // Some previews return a container. Read only geometry and role for its
        // children, then follow a single unambiguous path under the pointer.
        for _ in 0..<2 {
            guard [kAXGroupRole, "AXGenericElement", kAXButtonRole].contains(current.role),
                  prepare(current.element) else { break }
            var value: CFArray?
            guard AXUIElementCopyAttributeValues(current.element, kAXChildrenAttribute as CFString,
                                                  0, 9, &value) == .success,
                  let children = value as? [AXUIElement], children.count <= 8 else { break }
            let hits = children.compactMap { node($0) }
            guard hits.count <= 1 else { return nil }
            guard let child = hits.first else { break }
            inspect(child, into: &candidates)
            current = child
        }

        // A text/image hit can belong to a clickable wrapper. Never traverse
        // rows, lists, scroll areas, or the siblings of that hit.
        current = root
        for _ in 0..<2 {
            guard let parent = current.parent, let wrapper = node(parent) else { break }
            if [kAXButtonRole, "AXLink"].contains(wrapper.role) {
                inspect(wrapper, into: &candidates)
                break
            }
            guard [kAXGroupRole, "AXGenericElement"].contains(wrapper.role) else { break }
            current = wrapper
        }
        return DispatchTime.now() < deadline ? candidates.result : nil
    }

    private func node(_ element: AXUIElement, direct: Bool = false) -> Node? {
        guard let fields = read(element, [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXParentAttribute]),
              let role = fields[kAXRoleAttribute] as? String else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        var frame: CGRect?
        if let position = fields[kAXPositionAttribute], CFGetTypeID(position) == AXValueGetTypeID(),
           let dimensions = fields[kAXSizeAttribute], CFGetTypeID(dimensions) == AXValueGetTypeID(),
           AXValueGetValue(position as! AXValue, .cgPoint, &origin),
           AXValueGetValue(dimensions as! AXValue, .cgSize, &size) {
            frame = CGRect(origin: origin, size: size)
        }
        guard Self.accepts(role: role, frame: frame, point: point, direct: direct) else { return nil }
        let parent = fields[kAXParentAttribute].flatMap {
            CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil
        }
        return Node(element: element, role: role, parent: parent)
    }

    static func accepts(role: String, frame: CGRect?, point: CGPoint, direct: Bool) -> Bool {
        let group = role == kAXGroupRole || role == "AXGenericElement"
        guard group || ["AXLink", kAXButtonRole, kAXStaticTextRole, kAXTextAreaRole, kAXImageRole].contains(role)
        else { return false }
        guard let frame else { return direct && !group }
        // Avoid treating a whole pane as a message preview.
        return frame.contains(point) && (!group || (frame.width <= 960 && frame.height <= 540))
    }

    private func inspect(_ node: Node, into candidates: inout Candidates) {
        if node.role == kAXTextAreaRole {
            // A draft in the message composer is not a link preview.
            var editable = DarwinBoolean(false)
            guard AXUIElementIsAttributeSettable(node.element, kAXValueAttribute as CFString, &editable) == .success,
                  !editable.boolValue else { return }
        }
        guard node.role != kAXImageRole,
              let fields = read(node.element, [kAXURLAttribute, kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute])
        else { return }
        candidates.target(fields[kAXURLAttribute])
        let value = fields[kAXValueAttribute]
        if let url = value as? URL { candidates.target(url) }
        let richText = value as? NSAttributedString
        if let text = richText?.string ?? value as? String {
            let index = character(in: node.element)
            if let richText, let index, index < richText.length {
                let attributes = richText.attributes(at: index, effectiveRange: nil)
                candidates.target(attributes[.accessibilityLink] ?? attributes[.link])
            }
            candidates.label(text, character: index)
        }
        candidates.label(fields[kAXTitleAttribute] as? String)
        candidates.label(fields[kAXDescriptionAttribute] as? String)
    }

    private func character(in element: AXUIElement) -> Int? {
        var location = point
        var range = CFRange()
        var bounds = CGRect.zero
        var span: CFTypeRef?
        var rect: CFTypeRef?
        guard prepare(element), let position = AXValueCreate(.cgPoint, &location),
              AXUIElementCopyParameterizedAttributeValue(element, kAXRangeForPositionParameterizedAttribute as CFString,
                                                         position, &span) == .success,
              let span, CFGetTypeID(span) == AXValueGetTypeID(),
              AXValueGetValue(span as! AXValue, .cfRange, &range), range.length == 1, range.location >= 0,
              prepare(element),
              AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                         span, &rect) == .success,
              let rect, CFGetTypeID(rect) == AXValueGetTypeID(),
              AXValueGetValue(rect as! AXValue, .cgRect, &bounds), bounds.contains(point) else { return nil }
        return range.location
    }

    private func read(_ element: AXUIElement, _ names: [String]) -> [String: AnyObject]? {
        var fields: CFArray?
        guard prepare(element),
              AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &fields) == .success,
              let values = fields as? [AnyObject], values.count == names.count else { return nil }
        return Dictionary(uniqueKeysWithValues: zip(names, values))
    }

    private func prepare(_ element: AXUIElement) -> Bool {
        var owner: pid_t = 0
        let now = DispatchTime.now()
        guard now < deadline, AXUIElementGetPid(element, &owner) == .success, owner == pid else { return false }
        let seconds = Float(deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000_000
        return AXUIElementSetMessagingTimeout(element, min(0.012, seconds)) == .success
    }
}
