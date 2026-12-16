import Foundation

/// All rectangles use Accessibility coordinates in points, from the upper-left of the primary screen.
struct Monitor: Identifiable, Equatable {
    let id: String
    let name: String
    let frame: CGRect
    let visible: CGRect
    let builtIn: Bool

    static func fromCocoa(_ rect: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }

    static func containing(_ frame: CGRect, in monitors: [Monitor]) -> Monitor? {
        let candidates = monitors.map { screen -> (Monitor, CGFloat) in
            let overlap = screen.frame.intersection(frame)
            return (screen, overlap.width * overlap.height)
        }
        guard let best = candidates.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
        return best.0
    }

    static func configuration(_ monitors: [Monitor]) -> String {
        monitors.map(\.id).sorted().joined(separator: "|")
    }
}

struct Placement: Codable, Equatable {
    let configuration: String
    let monitorID: String
    let monitorName: String
    let workArea: CGRect
    let frame: CGRect

    init?(_ frame: CGRect, monitors: [Monitor]) {
        guard frame.isPlausible, let screen = Monitor.containing(frame, in: monitors),
              screen.visible.width > 0, screen.visible.height > 0 else { return nil }
        self.configuration = Monitor.configuration(monitors)
        self.monitorID = screen.id
        self.monitorName = screen.name
        self.workArea = screen.visible
        self.frame = frame
    }

    func destination(in monitors: [Monitor]) -> CGRect? {
        guard frame.isPlausible, workArea.isPlausible, let display = monitors.first(where: { $0.id == monitorID }),
              workArea.width > 0, workArea.height > 0 else { return nil }
        let area = display.visible
        guard area.width > 0, area.height > 0 else { return nil }

        // A window filling an axis should still fill it if the resolution or Dock changes.
        // Otherwise preserve its size in points and its fraction of the free space.
        func fit(_ origin: CGFloat, _ length: CGFloat, _ oldStart: CGFloat, _ oldLength: CGFloat,
                 _ start: CGFloat, _ available: CGFloat) -> (CGFloat, CGFloat) {
            let fills = abs(length - oldLength) <= 3 && abs(origin - oldStart) <= 3
            let size = fills ? available : min(length, available)
            let fraction = (origin - oldStart) / max(1, oldLength - length)
            let offset = min(1, max(0, fraction)) * (available - size)
            return ((start + offset).rounded(), size.rounded())
        }
        let (x, width) = fit(frame.minX, frame.width, workArea.minX, workArea.width, area.minX, area.width)
        let (y, height) = fit(frame.minY, frame.height, workArea.minY, workArea.height, area.minY, area.height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

extension CGRect {
    var isPlausible: Bool {
        !isNull && !isInfinite && width > 0 && height > 0 &&
        [origin.x, origin.y, width, height].allSatisfy { $0.isFinite && abs($0) < 1_000_000 }
    }

    func close(to other: CGRect) -> Bool {
        abs(minX - other.minX) <= 2 && abs(minY - other.minY) <= 2 &&
        abs(width - other.width) <= 2 && abs(height - other.height) <= 2
    }
}
