import SwiftUI

public enum DSPGlyphKind: String, CaseIterable, Identifiable {
    case isolation
    case inputHPF
    case gate
    case eq
    case deEsser
    case compressor
    case limiter
    case plugins

    public var id: String { rawValue }
}

/// Precision pro-audio vector glyphs styled after Logic Pro / FabFilter hardware schematics.
public struct ProAudioGlyph: View {
    let kind: DSPGlyphKind
    let color: Color
    let size: CGFloat

    public init(kind: DSPGlyphKind, color: Color = Theme.cyan, size: CGFloat = 14) {
        self.kind = kind
        self.color = color
        self.size = size
    }

    public var body: some View {
        Canvas { ctx, sz in
            let w = sz.width
            let h = sz.height
            let stroke = StrokeStyle(lineWidth: max(1.25, w * 0.105), lineCap: .round, lineJoin: .round)

            switch kind {
            case .isolation:
                // Acoustic shield arc + crisp center vocal waveform bars
                var shield = Path()
                shield.move(to: CGPoint(x: w * 0.14, y: h * 0.28))
                shield.addQuadCurve(to: CGPoint(x: w * 0.50, y: h * 0.12), control: CGPoint(x: w * 0.28, y: h * 0.12))
                shield.addQuadCurve(to: CGPoint(x: w * 0.86, y: h * 0.28), control: CGPoint(x: w * 0.72, y: h * 0.12))
                ctx.stroke(shield, with: .color(color.opacity(0.6)), style: StrokeStyle(lineWidth: max(1.0, w * 0.08), lineCap: .round))

                let heights: [CGFloat] = [0.24, 0.48, 0.62, 0.42, 0.22]
                let xs: [CGFloat] = [0.20, 0.35, 0.50, 0.65, 0.80]
                for i in 0..<heights.count {
                    let barH = h * heights[i]
                    let x = w * xs[i]
                    var bar = Path()
                    bar.move(to: CGPoint(x: x, y: h * 0.56 - barH * 0.5))
                    bar.addLine(to: CGPoint(x: x, y: h * 0.56 + barH * 0.5))
                    ctx.stroke(bar, with: .color(color), style: stroke)
                }

            case .inputHPF:
                // 24 dB/oct High-Pass Filter slope curve + subtle reference line
                var ref = Path()
                ref.move(to: CGPoint(x: w * 0.10, y: h * 0.34))
                ref.addLine(to: CGPoint(x: w * 0.90, y: h * 0.34))
                ctx.stroke(ref, with: .color(color.opacity(0.24)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))

                var curve = Path()
                curve.move(to: CGPoint(x: w * 0.10, y: h * 0.84))
                curve.addLine(to: CGPoint(x: w * 0.30, y: h * 0.44))
                curve.addQuadCurve(to: CGPoint(x: w * 0.50, y: h * 0.34), control: CGPoint(x: w * 0.37, y: h * 0.34))
                curve.addLine(to: CGPoint(x: w * 0.90, y: h * 0.34))
                ctx.stroke(curve, with: .color(color), style: stroke)

                let dot = Path(ellipseIn: CGRect(x: w * 0.36, y: h * 0.27, width: w * 0.14, height: w * 0.14))
                ctx.fill(dot, with: .color(color))

            case .gate:
                // Noise gate threshold dashed line + stepped transfer curve
                var thresh = Path()
                thresh.move(to: CGPoint(x: w * 0.44, y: h * 0.14))
                thresh.addLine(to: CGPoint(x: w * 0.44, y: h * 0.86))
                ctx.stroke(thresh, with: .color(color.opacity(0.42)), style: StrokeStyle(lineWidth: 0.9, dash: [2, 2]))

                var p = Path()
                p.move(to: CGPoint(x: w * 0.10, y: h * 0.84))
                p.addLine(to: CGPoint(x: w * 0.44, y: h * 0.84))
                p.addLine(to: CGPoint(x: w * 0.44, y: h * 0.52))
                p.addLine(to: CGPoint(x: w * 0.88, y: h * 0.14))
                ctx.stroke(p, with: .color(color), style: stroke)

            case .eq:
                // 4-band parametric EQ response curve with two tiny nodes
                var axis = Path()
                axis.move(to: CGPoint(x: w * 0.08, y: h * 0.54))
                axis.addLine(to: CGPoint(x: w * 0.92, y: h * 0.54))
                ctx.stroke(axis, with: .color(color.opacity(0.24)), style: StrokeStyle(lineWidth: 0.8))

                var eq = Path()
                eq.move(to: CGPoint(x: w * 0.08, y: h * 0.54))
                eq.addCurve(to: CGPoint(x: w * 0.36, y: h * 0.72), control1: CGPoint(x: w * 0.18, y: h * 0.34), control2: CGPoint(x: w * 0.27, y: h * 0.72))
                eq.addCurve(to: CGPoint(x: w * 0.70, y: h * 0.28), control1: CGPoint(x: w * 0.48, y: h * 0.72), control2: CGPoint(x: w * 0.56, y: h * 0.28))
                eq.addCurve(to: CGPoint(x: w * 0.92, y: h * 0.42), control1: CGPoint(x: w * 0.80, y: h * 0.28), control2: CGPoint(x: w * 0.84, y: h * 0.42))
                ctx.stroke(eq, with: .color(color), style: stroke)

                let r = w * 0.08
                ctx.fill(Path(ellipseIn: CGRect(x: w * 0.36 - r, y: h * 0.72 - r, width: r * 2, height: r * 2)), with: .color(color))
                ctx.fill(Path(ellipseIn: CGRect(x: w * 0.70 - r, y: h * 0.28 - r, width: r * 2, height: r * 2)), with: .color(color))

            case .deEsser:
                // Split-band high-frequency sibilance ducking notch
                var fillPath = Path()
                fillPath.move(to: CGPoint(x: w * 0.52, y: h * 0.34))
                fillPath.addCurve(to: CGPoint(x: w * 0.68, y: h * 0.76), control1: CGPoint(x: w * 0.59, y: h * 0.34), control2: CGPoint(x: w * 0.60, y: h * 0.76))
                fillPath.addCurve(to: CGPoint(x: w * 0.84, y: h * 0.34), control1: CGPoint(x: w * 0.76, y: h * 0.76), control2: CGPoint(x: w * 0.77, y: h * 0.34))
                fillPath.closeSubpath()
                ctx.fill(fillPath, with: .color(color.opacity(0.22)))

                var line = Path()
                line.move(to: CGPoint(x: w * 0.10, y: h * 0.34))
                line.addLine(to: CGPoint(x: w * 0.52, y: h * 0.34))
                line.addCurve(to: CGPoint(x: w * 0.68, y: h * 0.76), control1: CGPoint(x: w * 0.59, y: h * 0.34), control2: CGPoint(x: w * 0.60, y: h * 0.76))
                line.addCurve(to: CGPoint(x: w * 0.84, y: h * 0.34), control1: CGPoint(x: w * 0.76, y: h * 0.76), control2: CGPoint(x: w * 0.77, y: h * 0.34))
                line.addLine(to: CGPoint(x: w * 0.92, y: h * 0.34))
                ctx.stroke(line, with: .color(color), style: stroke)

                var arrow = Path()
                arrow.move(to: CGPoint(x: w * 0.68, y: h * 0.18))
                arrow.addLine(to: CGPoint(x: w * 0.68, y: h * 0.56))
                ctx.stroke(arrow, with: .color(color), style: StrokeStyle(lineWidth: max(1.0, w * 0.085), lineCap: .round))

            case .compressor:
                // Soft-knee gain transfer curve vs 1:1 unity diagonal
                var unity = Path()
                unity.move(to: CGPoint(x: w * 0.12, y: h * 0.86))
                unity.addLine(to: CGPoint(x: w * 0.88, y: h * 0.12))
                ctx.stroke(unity, with: .color(color.opacity(0.28)), style: StrokeStyle(lineWidth: 0.9, dash: [2, 2]))

                var comp = Path()
                comp.move(to: CGPoint(x: w * 0.12, y: h * 0.86))
                comp.addLine(to: CGPoint(x: w * 0.42, y: h * 0.56))
                comp.addQuadCurve(to: CGPoint(x: w * 0.58, y: h * 0.44), control: CGPoint(x: w * 0.48, y: h * 0.49))
                comp.addLine(to: CGPoint(x: w * 0.88, y: h * 0.34))
                ctx.stroke(comp, with: .color(color), style: stroke)

            case .limiter:
                // Brickwall ceiling line + hard-clamped curve
                var ceil = Path()
                ceil.move(to: CGPoint(x: w * 0.10, y: h * 0.28))
                ceil.addLine(to: CGPoint(x: w * 0.90, y: h * 0.28))
                ctx.stroke(ceil, with: .color(color.opacity(0.45)), style: StrokeStyle(lineWidth: 1.0, dash: [2, 2]))

                var lim = Path()
                lim.move(to: CGPoint(x: w * 0.12, y: h * 0.84))
                lim.addLine(to: CGPoint(x: w * 0.56, y: h * 0.28))
                lim.addLine(to: CGPoint(x: w * 0.88, y: h * 0.28))
                ctx.stroke(lim, with: .color(color), style: stroke)

            case .plugins:
                // 3-slot hardware FX rack units with micro LEDs
                for i in 0..<3 {
                    let y = h * (0.14 + CGFloat(i) * 0.28)
                    let rect = CGRect(x: w * 0.12, y: y, width: w * 0.76, height: h * 0.20)
                    ctx.stroke(
                        Path(roundedRect: rect, cornerRadius: w * 0.06),
                        with: .color(color.opacity(i == 1 ? 1.0 : 0.72)),
                        style: StrokeStyle(lineWidth: max(1.0, w * 0.08))
                    )
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: w * 0.21, y: y + h * 0.065, width: w * 0.07, height: w * 0.07)),
                        with: .color(color)
                    )
                    var bar = Path()
                    bar.move(to: CGPoint(x: w * 0.36, y: y + h * 0.10))
                    bar.addLine(to: CGPoint(x: w * 0.78, y: y + h * 0.10))
                    ctx.stroke(bar, with: .color(color.opacity(0.65)), style: StrokeStyle(lineWidth: max(1.0, w * 0.07), lineCap: .round))
                }
            }
        }
        .frame(width: size, height: size)
    }
}

/// Recessed studio hardware badge wrapping a ProAudioGlyph (used as clickable bypass icon on Chain rows).
public struct StageGlyphBadge: View {
    let kind: DSPGlyphKind
    let accent: Color
    let enabled: Bool
    let size: CGFloat

    public init(kind: DSPGlyphKind, accent: Color, enabled: Bool, size: CGFloat = 26) {
        self.kind = kind
        self.accent = accent
        self.enabled = enabled
        self.size = size
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(enabled ? accent.opacity(0.14) : Theme.recessedTrack)
            ProAudioGlyph(kind: kind, color: enabled ? accent : Theme.text2.opacity(0.5), size: size * 0.62)
        }
        .frame(width: size, height: size)
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(enabled ? accent.opacity(0.45) : Theme.hairline, lineWidth: 0.75)
        )
    }
}
