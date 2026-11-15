import AppKit
import SwiftUI

/// Blurs what is behind the window (SwiftUI materials only blur in-window content).
struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Smoked-glass slab with a faint static dot grid.
struct PanelBackground: View {
    var snapshot = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if !reduceTransparency && !snapshot { VisualEffectBackground() }
            Theme.window.opacity(reduceTransparency || snapshot ? 1 : 0.82)
            Canvas { ctx, size in
                let pitch: CGFloat = 12
                var path = Path()
                var y: CGFloat = pitch / 2
                while y < size.height {
                    var x: CGFloat = pitch / 2
                    while x < size.width {
                        path.addEllipse(in: CGRect(x: x, y: y, width: 1, height: 1))
                        x += pitch
                    }
                    y += pitch
                }
                ctx.fill(path, with: .color(.white.opacity(0.04)))
            }
        }
        .ignoresSafeArea()
    }
}

/// Vertical state rail on a card's leading edge; its shape carries the phase.
struct PhaseRail: View {
    let color: Color
    let kind: RailKind
    let dotted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scan: CGFloat = -0.2

    var body: some View {
        GeometryReader { geo in
            let width: CGFloat = kind == .hairline ? 1 : 3
            ZStack(alignment: .top) {
                if dotted {
                    Path { p in
                        p.move(to: CGPoint(x: width / 2, y: 0))
                        p.addLine(to: CGPoint(x: width / 2, y: geo.size.height))
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: width, dash: [2, 3]))
                } else {
                    Rectangle().fill(color.opacity(kind == .scan ? 0.35 : 1))
                }
                if kind == .scan && !dotted {
                    LinearGradient(colors: [.clear, color, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 24)
                        .offset(y: reduceMotion ? 0 : scan * geo.size.height)
                        .opacity(reduceMotion ? 0 : 1)
                        .shadow(color: color.opacity(0.6), radius: 4)
                }
            }
            .frame(width: width)
            .clipped()
        }
        .frame(width: kind == .hairline ? 1 : 3)
        .onAppear {
            guard kind == .scan, !reduceMotion else { return }
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { scan = 1.0 }
        }
    }
}

/// 45° hazard stripes for the approval band.
struct HazardStripes: View {
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color.opacity(0.10)))
            var x: CGFloat = -size.height
            while x < size.width + size.height {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + 3, y: size.height))
                p.addLine(to: CGPoint(x: x + 3 + size.height, y: 0))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                p.closeSubpath()
                ctx.fill(p, with: .color(color.opacity(0.18)))
                x += 6
            }
        }
        .drawingGroup()
    }
}

/// Empty-state radar sweep.
struct Radar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var angle: Double = 45

    var body: some View {
        ZStack {
            ForEach([64.0, 44.0, 24.0], id: \.self) { d in
                Circle().stroke(Theme.hairline, lineWidth: 1).frame(width: d, height: d)
            }
            Circle()
                .fill(AngularGradient(colors: [Theme.cyan.opacity(0.35), .clear, .clear], center: .center))
                .frame(width: 64, height: 64)
                .rotationEffect(.degrees(angle))
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 4).repeatForever(autoreverses: false)) { angle = 405 }
        }
    }
}

/// Pulsing dot used in the header approval badge.
struct PulsingDot: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false

    var body: some View {
        Circle().fill(color).frame(width: 6, height: 6)
            .shadow(color: color, radius: 3)
            .scaleEffect(on && !reduceMotion ? 1.35 : 1)
            .opacity(on && !reduceMotion ? 0.7 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { on = true }
            }
    }
}
