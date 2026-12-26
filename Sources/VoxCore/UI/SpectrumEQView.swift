import SwiftUI
import CVoxDSP

private final class EQDragState: ObservableObject {
    @Published var draggingBand: Int? = nil
}

/// Isolated pure-Canvas 2048-pt FFT spectrum layer — ZERO layout invalidation at 24-60fps!
private struct LiveFFTCanvas: View {
    @ObservedObject var meters: MeterBus
    let channelID: String

    var body: some View {
        let spectrumDb = (meters.channelMeters[channelID] ?? MeterData()).spectrum
        Canvas { ctx, sz in
            guard spectrumDb.count > 4 else { return }
            var specPath = Path()
            specPath.move(to: CGPoint(x: 0, y: sz.height))
            for i in 0..<spectrumDb.count {
                let x = (CGFloat(i) / CGFloat(spectrumDb.count - 1)) * sz.width
                let db = max(-90.0, min(0.0, spectrumDb[i]))
                let y = sz.height * (1.0 - CGFloat((db + 90.0) / 90.0))
                specPath.addLine(to: CGPoint(x: x, y: y))
            }
            specPath.addLine(to: CGPoint(x: sz.width, y: sz.height))
            specPath.closeSubpath()

            ctx.fill(
                specPath,
                with: .linearGradient(
                    Gradient(colors: [Theme.cyan.opacity(0.34), Theme.cyan.opacity(0.03)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: sz.height)
                )
            )
        }
        .allowsHitTesting(false)
    }
}

/// Interactive Draggable 4-Band Parametric EQ Curve layered over an isolated live FFT Canvas
public struct SpectrumEQView: View {
    @Binding var dsp: DSPSettingsModel
    let meters: MeterBus
    let channelID: String
    let onCommit: () -> Void

    @StateObject private var dragState = EQDragState()

    private let minFreq: Float = 20.0
    private let maxFreq: Float = 20000.0
    private let minGainDb: Float = -18.0
    private let maxGainDb: Float = 18.0

    private let bandColors: [Color] = [Theme.cyan, Theme.amber, Theme.emerald, Theme.violet]
    private let gridFreqs: [Float] = [50, 100, 200, 500, 1000, 2000, 5000, 10000]

    public init(dsp: Binding<DSPSettingsModel>, meters: MeterBus, channelID: String, onCommit: @escaping () -> Void) {
        self._dsp = dsp
        self.meters = meters
        self.channelID = channelID
        self.onCommit = onCommit
    }

    private func xForFreq(_ f: Float, width: CGFloat) -> CGFloat {
        let clamped = max(minFreq, min(maxFreq, f))
        let norm = logf(clamped / minFreq) / logf(maxFreq / minFreq)
        return CGFloat(norm) * width
    }

    private func freqForX(_ x: CGFloat, width: CGFloat) -> Float {
        let norm = Float(max(0, min(1, x / max(1, width))))
        return minFreq * powf(maxFreq / minFreq, norm)
    }

    private func yForGain(_ db: Float, height: CGFloat) -> CGFloat {
        let clamped = max(minGainDb, min(maxGainDb, db))
        let norm = (clamped - minGainDb) / (maxGainDb - minGainDb)
        return height * (1.0 - CGFloat(norm))
    }

    private func gainForY(_ y: CGFloat, height: CGFloat) -> Float {
        let norm = Float(1.0 - max(0, min(1, y / max(1, height))))
        return minGainDb + norm * (maxGainDb - minGainDb)
    }

    public var body: some View {
        ZStack {
            Theme.bg0

            // Layer 1: High-FPS live FFT spectrum (isolated — never triggers EQ/GeometryReader rebuild!)
            LiveFFTCanvas(meters: meters, channelID: channelID)

            // Layer 2: Static Grid + Mathematical EQ Transfer Curve + Interactive Draggable Handles
            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    Canvas { ctx, sz in
                        for gf in gridFreqs {
                            let x = xForFreq(gf, width: sz.width)
                            var p = Path()
                            p.move(to: CGPoint(x: x, y: 0))
                            p.addLine(to: CGPoint(x: x, y: sz.height))
                            ctx.stroke(p, with: .color(Theme.hairline.opacity(0.45)), lineWidth: 0.5)

                            let label = gf >= 1000 ? "\(Int(gf / 1000))k" : "\(Int(gf))"
                            ctx.draw(
                                Text(label).font(.system(size: 9, design: .monospaced)).foregroundColor(Theme.text2),
                                at: CGPoint(x: x + 2, y: sz.height - 9),
                                anchor: .leading
                            )
                        }
                        for gdb in [-12, -6, 0, 6, 12] {
                            let y = yForGain(Float(gdb), height: sz.height)
                            var p = Path()
                            p.move(to: CGPoint(x: 0, y: y))
                            p.addLine(to: CGPoint(x: sz.width, y: y))
                            ctx.stroke(
                                p,
                                with: .color(gdb == 0 ? Theme.text2.opacity(0.55) : Theme.hairline.opacity(0.35)),
                                lineWidth: gdb == 0 ? 1.0 : 0.5
                            )
                        }

                        var cParams = dsp.toCParams()
                        var curve = Path()
                        var fillCurve = Path()
                        let zeroY = yForGain(0, height: sz.height)
                        let steps = 160

                        for i in 0...steps {
                            let x = (CGFloat(i) / CGFloat(steps)) * sz.width
                            let f = freqForX(x, width: sz.width)
                            let db = vox_dsp_eq_magnitude_db(&cParams, 48000, f)
                            let y = yForGain(db, height: sz.height)
                            if i == 0 {
                                curve.move(to: CGPoint(x: x, y: y))
                                fillCurve.move(to: CGPoint(x: x, y: zeroY))
                                fillCurve.addLine(to: CGPoint(x: x, y: y))
                            } else {
                                curve.addLine(to: CGPoint(x: x, y: y))
                                fillCurve.addLine(to: CGPoint(x: x, y: y))
                            }
                        }
                        fillCurve.addLine(to: CGPoint(x: sz.width, y: zeroY))
                        fillCurve.closeSubpath()

                        ctx.fill(fillCurve, with: .color(Theme.cyan.opacity(dsp.bypassAll ? 0.04 : 0.12)))
                        ctx.stroke(
                            curve,
                            with: .color(dsp.bypassAll ? Theme.text2 : Theme.cyan),
                            style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
                        )

                        if dsp.hpfEnabled && !dsp.bypassAll {
                            let hx = xForFreq(dsp.hpfFreqHz, width: sz.width)
                            var hp = Path()
                            hp.move(to: CGPoint(x: hx, y: 0))
                            hp.addLine(to: CGPoint(x: hx, y: sz.height))
                            ctx.stroke(hp, with: .color(Theme.coral.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        }
                    }

                    ForEach(0..<min(4, dsp.eqBands.count), id: \.self) { idx in
                        let band = dsp.eqBands[idx]
                        let color = bandColors[idx % bandColors.count]
                        let x = xForFreq(band.freqHz, width: size.width)
                        let y = yForGain(band.gainDb, height: size.height)

                        ZStack {
                            Circle()
                                .fill(band.enabled ? color : Theme.bg3)
                                .frame(width: dragState.draggingBand == idx ? 18 : 14, height: dragState.draggingBand == idx ? 18 : 14)
                                .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.5))
                                .shadow(color: band.enabled ? color.opacity(0.65) : .clear, radius: 5)
                            Text("\(idx + 1)")
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundColor(band.enabled ? Theme.bg0 : Theme.text2)
                        }
                        .position(x: x, y: y)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    dragState.draggingBand = idx
                                    var updated = dsp
                                    updated.eqEnabled = true
                                    updated.eqBands[idx].enabled = true
                                    updated.eqBands[idx].freqHz = max(30, min(18000, freqForX(val.location.x, width: size.width)))
                                    updated.eqBands[idx].gainDb = max(-15, min(15, gainForY(val.location.y, height: size.height)))
                                    dsp = updated
                                    onCommit()
                                }
                                .onEnded { _ in
                                    dragState.draggingBand = nil
                                    onCommit()
                                }
                        )
                        .onTapGesture(count: 2) {
                            var updated = dsp
                            updated.eqBands[idx].gainDb = 0
                            dsp = updated
                            onCommit()
                        }
                    }

                    if let idx = dragState.draggingBand, idx < dsp.eqBands.count {
                        let b = dsp.eqBands[idx]
                        let freqStr = b.freqHz >= 1000 ? String(format: "%.2f kHz", b.freqHz / 1000) : String(format: "%.0f Hz", b.freqHz)
                        Text("\(b.name)  \(freqStr)  \(String(format: "%+.1f dB", b.gainDb))")
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text0)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Theme.bg2.opacity(0.95))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(bandColors[idx], lineWidth: 1))
                            .cornerRadius(4)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .padding(8)
                    }
                }
            }
        }
        .frame(height: 144)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline, lineWidth: 1))
    }
}
