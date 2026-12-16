import AppKit
import ColorSync

enum MonitorProvider {
    @MainActor static func current() -> [Monitor] {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return [] }
        let top = primary.frame.maxY
        var seen = Set<String>()
        return screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  !screen.frame.isEmpty, !screen.visibleFrame.isEmpty else { return nil }
            let display = number.uint32Value
            let builtIn = CGDisplayIsBuiltin(display) != 0
            let identity: String
            if let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() {
                identity = CFUUIDCreateString(nil, uuid) as String
            } else {
                identity = "\(CGDisplayVendorNumber(display))-\(CGDisplayModelNumber(display))-\(CGDisplaySerialNumber(display))"
            }
            let key = builtIn ? "builtin" : identity
            let id = seen.insert(key).inserted ? key : "\(key)-\(display)"
            return Monitor(id: id, name: screen.localizedName,
                           frame: Monitor.fromCocoa(screen.frame, primaryTop: top),
                           visible: Monitor.fromCocoa(screen.visibleFrame, primaryTop: top),
                           builtIn: builtIn)
        }
    }
}
