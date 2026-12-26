import SwiftUI

/// 24-60fps Hardware-Style Segmented Stereo LED Peak/RMS Meter
public struct StereoLEDMeter: View {
    let peakL: Float
    let peakR: Float
    let rmsL: Float
    let rmsR: Float
    let segments: Int

    public init(peakL: Float, peakR: Float, rmsL: Float = -96, rmsR: Float = -96, segments: Int = 32) {
        self.peakL = peakL
        self.peakR = peakR
        self.rmsL = rmsL
        self.rmsR = rmsR
        self.segments = segments
    }

    private func norm(_ db: Float) -> CGFloat {
        let clamped = max(-60.0, min(0.0, db))
        return CGFloat((clamped + 60.0) / 60.0)
    }

    public var body: some View {
        Canvas { ctx, size in
            let bg = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3)
            ctx.fill(bg, with: .color(Theme.recessedTrack))

            let inset: CGFloat = 2
            let innerW = max(2, size.width - inset * 2)
            let innerH = max(2, size.height - inset * 2)
            let colW = max(1.5, (innerW - 2) * 0.5)
            let gap: CGFloat = 1.5
            let segH = max(1.5, (innerH - CGFloat(segments - 1) * gap) / CGFloat(segments))
            let vals = [(norm(peakL), norm(rmsL)), (norm(peakR), norm(rmsR))]

            for c in 0..<2 {
                let x = inset + CGFloat(c) * (colW + 2)
                let (pN, rN) = vals[c]
                let litPeak = Int(round(pN * CGFloat(segments)))
                let litRms  = Int(round(rN * CGFloat(segments)))

                for s in 0..<segments {
                    let frac = CGFloat(s + 1) / CGFloat(segments)
                    let y = inset + innerH - CGFloat(s + 1) * segH - CGFloat(s) * gap
                    let rect = CGRect(x: x, y: y, width: colW, height: segH)

                    let baseColor: Color
                    if frac > 0.90 { baseColor = Theme.coral }
                    else if frac > 0.72 { baseColor = Theme.amber }
                    else { baseColor = Theme.emerald }

                    if s < litRms {
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(baseColor))
                    } else if s < litPeak {
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(baseColor.opacity(0.62)))
                    } else {
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(Theme.controlSurface.opacity(0.45)))
                    }
                }
            }
        }
    }
}

/// Horizontal Stereo LED Meter for Master Footer
public struct HorizontalStereoLEDMeter: View {
    let peakL: Float
    let peakR: Float
    let rmsL: Float
    let rmsR: Float
    let segments: Int

    public init(peakL: Float, peakR: Float, rmsL: Float = -96, rmsR: Float = -96, segments: Int = 18) {
        self.peakL = peakL
        self.peakR = peakR
        self.rmsL = rmsL
        self.rmsR = rmsR
        self.segments = segments
    }

    private func norm(_ db: Float) -> CGFloat {
        let clamped = max(-60.0, min(0.0, db))
        return CGFloat((clamped + 60.0) / 60.0)
    }

    public var body: some View {
        Canvas { ctx, size in
            let rowGap: CGFloat = 2
            let rowH = max(2, (size.height - rowGap) * 0.5)
            let gap: CGFloat = 1.5
            let segW = max(1.5, (size.width - CGFloat(segments - 1) * gap) / CGFloat(segments))
            let vals = [(norm(peakL), norm(rmsL)), (norm(peakR), norm(rmsR))]

            for r in 0..<2 {
                let y = CGFloat(r) * (rowH + rowGap)
                let (pN, rN) = vals[r]
                let litPeak = Int(round(pN * CGFloat(segments)))
                let litRms  = Int(round(rN * CGFloat(segments)))

                for s in 0..<segments {
                    let frac = CGFloat(s + 1) / CGFloat(segments)
                    let x = CGFloat(s) * (segW + gap)
                    let rect = CGRect(x: x, y: y, width: segW, height: rowH)
                    let baseColor: Color
                    if frac > 0.90 { baseColor = Theme.coral }
                    else if frac > 0.72 { baseColor = Theme.amber }
                    else { baseColor = Theme.emerald }

                    if s < litRms {
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(baseColor))
                    } else if s < litPeak {
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(baseColor.opacity(0.6)))
                    } else {
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(Theme.recessedTrack))
                    }
                }
            }
        }
    }
}

/// Horizontal Gain Reduction Meter — pure Canvas (zero layout invalidation)
public struct GainReductionBar: View {
    let label: String
    let grDb: Float
    let maxDb: Float
    let color: Color

    public init(label: String, grDb: Float, maxDb: Float = 18.0, color: Color = Theme.silver) {
        self.label = label
        self.grDb = grDb
        self.maxDb = maxDb
        self.color = color
    }

    public var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Theme.text2)
                Spacer()
                Text(grDb > 0.1 ? String(format: "-%.1f dB", grDb) : "0.0 dB")
                    .font(Theme.mono10)
                    .foregroundColor(grDb > 0.2 ? color : Theme.text2)
                    .monospacedDigit()
                    .frame(width: 52, alignment: .trailing)
            }
            Canvas { ctx, size in
                let bg = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 2.5)
                ctx.fill(bg, with: .color(Theme.recessedTrack))
                let frac = CGFloat(min(1.0, max(0.0, grDb / maxDb)))
                if frac > 0.002 {
                    let w = size.width * frac
                    let bar = Path(roundedRect: CGRect(x: size.width - w, y: 0, width: w, height: size.height), cornerRadius: 2.5)
                    ctx.fill(bar, with: .color(color))
                }
            }
            .frame(height: 5)
        }
    }
}
