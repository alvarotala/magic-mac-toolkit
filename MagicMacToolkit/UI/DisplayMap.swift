import SwiftUI

/// A point-scaled map of the user's actual desktop. It never reads screen pixels.
struct DisplayMap: View {
    let monitors: [Monitor]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Panel {
            VStack(spacing: 0) {
                GeometryReader { reader in
                    let bounds = monitors.reduce(CGRect.null) { $0.union($1.frame) }
                    let scale = min((reader.size.width - 68) / max(1, bounds.width),
                                    (reader.size.height - 58) / max(1, bounds.height))
                    ZStack {
                        Canvas { context, size in
                            for x in stride(from: 6.0, to: size.width, by: 14) {
                                for y in stride(from: 6.0, to: size.height, by: 14) {
                                    let dot = CGRect(x: x, y: y, width: 1.45, height: 1.45)
                                    context.fill(Path(ellipseIn: dot), with: .color(.primary.opacity(0.12)))
                                }
                            }
                        }
                        if monitors.isEmpty { ProgressView("Detectando pantallas…") }
                        ForEach(Array(monitors.enumerated()), id: \.element.id) { index, monitor in
                            let frame = monitor.frame
                            let width = max(4, frame.width * scale - 14)
                            let height = max(4, frame.height * scale - 12)
                            DisplayDrawing(builtIn: monitor.builtIn, index: index)
                                .frame(width: width, height: height)
                                .position(x: reader.size.width / 2 + (frame.midX - bounds.midX) * scale,
                                          y: reader.size.height / 2 + (frame.midY - bounds.midY) * scale - 6)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .frame(height: 211)
                .background(Color.magic.opacity(scheme == .dark ? 0.08 : 0.047))
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { legend }.fixedSize()
                    VStack(alignment: .leading, spacing: 10) { legend }
                }.padding(.vertical, 13).padding(.horizontal, 16)
            }.clipShape(RoundedRectangle(cornerRadius: 13))
        }
    }

    @ViewBuilder private var legend: some View {
        ForEach(Array(monitors.enumerated()), id: \.element.id) { index, monitor in
            HStack(spacing: 7) {
                Circle().fill(DisplayDrawing.color(index)).frame(width: 8, height: 8)
                Text(monitor.name).fontWeight(.medium).lineLimit(1)
                Text("\(Int(monitor.frame.width)) × \(Int(monitor.frame.height))")
                    .foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }.font(.system(size: 12))
        }
    }
}

struct DisplayDrawing: View {
    let builtIn: Bool
    let index: Int

    static func color(_ index: Int) -> Color {
        [Color.magic, Color(red: 0.04, green: 0.62, blue: 0.71), .orange, .pink][index % 4]
    }

    var body: some View {
        let color = Self.color(index)
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let unit = min(w / 165, h / 105)
            let outer = CGRect(origin: .zero, size: size)
            let metal = Gradient(colors: [.gray, Color(white: 0.90), Color(white: 0.76), .gray])
            let baseWidth = builtIn ? w * 1.10 : w * 0.34
            let baseY = h + (builtIn ? 0 : unit * 11)
            if !builtIn {
                let support = CGRect(x: w * 0.43, y: h - 1, width: w * 0.14, height: unit * 13)
                context.fill(Path(support), with: .linearGradient(Gradient(colors: [.gray, Color(white: 0.8)]),
                                                                  startPoint: CGPoint(x: 0, y: h),
                                                                  endPoint: CGPoint(x: 0, y: baseY)))
            }
            let foot = CGRect(x: (w - baseWidth) / 2, y: baseY, width: baseWidth, height: 4 * unit)
            context.fill(Path(roundedRect: foot, cornerRadius: 2 * unit),
                         with: .linearGradient(metal, startPoint: CGPoint(x: foot.minX, y: 0),
                                                endPoint: CGPoint(x: foot.maxX, y: 0)))
            let bezel = Path(roundedRect: outer, cornerRadius: unit * (builtIn ? 7 : 5))
            context.fill(bezel, with: .color(Color(white: 0.11)))
            context.stroke(bezel, with: .color(Color(white: 0.44)), lineWidth: unit)
            let inner = outer.insetBy(dx: unit * 3.4, dy: unit * 3.4)
            let screen = Path(roundedRect: inner, cornerRadius: unit * 3)
            context.clip(to: screen)
            let dark = Color(red: 0.11, green: 0.10, blue: 0.37)
            let pale = index % 2 == 0 ? Color(red: 0.96, green: 0.70, blue: 1) : Color(red: 0.55, green: 1, blue: 0.9)
            context.fill(screen, with: .linearGradient(Gradient(colors: [pale, color, dark]),
                                                        startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
            // Layered curves form a miniature wallpaper, independently of the user's apps.
            for layer in 0..<4 {
                let n = CGFloat(layer)
                var wave = Path()
                wave.move(to: CGPoint(x: 0, y: h * (0.31 + n * 0.16)))
                wave.addCurve(to: CGPoint(x: w, y: h * (0.03 + n * 0.16)),
                              control1: CGPoint(x: w * 0.38, y: h * (1.10 + n * 0.13)),
                              control2: CGPoint(x: w * (0.64 - n * 0.05), y: -h * (0.23 - n * 0.21)))
                wave.addLine(to: CGPoint(x: w, y: h))
                wave.addLine(to: CGPoint(x: 0, y: h))
                wave.closeSubpath()
                let gradient = layer.isMultiple(of: 2) ? [dark, color, pale] : [color, pale, color]
                context.fill(wave, with: .linearGradient(Gradient(colors: gradient),
                                                            startPoint: CGPoint(x: w * 0.12, y: h * 0.55),
                                                            endPoint: CGPoint(x: w * 0.94, y: h * 0.95)))
            }
            if builtIn {
                let notch = CGRect(x: w * 0.445, y: 2 * unit, width: w * 0.11, height: unit * 5)
                context.fill(Path(roundedRect: notch, cornerRadius: unit * 1.6), with: .color(Color(white: 0.11)))
            }
        }
        .shadow(color: .black.opacity(0.14), radius: 5, y: 4)
    }
}
