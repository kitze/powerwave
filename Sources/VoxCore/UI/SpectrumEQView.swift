import SwiftUI
import CVoxDSP

private final class EQDragState: ObservableObject {
    @Published var draggingBand: Int? = nil
    @Published var selectedBand: Int? = nil
}

/// Isolated pure-Canvas 2048-pt FFT spectrum layer with smooth Bezier contour + decaying peak-hold ghost line.
private struct LiveFFTCanvas: View {
    @ObservedObject var meters: MeterBus
    let channelID: String
    @State private var peakHoldDb: [Float] = Array(repeating: -96, count: 96)

    private let minDisplayDb: Float = -84.0
    private let maxDisplayDb: Float = -6.0

    var body: some View {
        let spectrumDb = (meters.channelMeters[channelID] ?? MeterData()).spectrum
        Canvas { ctx, sz in
            guard spectrumDb.count > 4 else { return }
            let count = spectrumDb.count
            let spanDb = maxDisplayDb - minDisplayDb

            func point(at i: Int, db rawDb: Float) -> CGPoint {
                let x = (CGFloat(i) / CGFloat(count - 1)) * sz.width
                let clamped = max(minDisplayDb, min(maxDisplayDb, rawDb))
                let norm = (clamped - minDisplayDb) / spanDb
                return CGPoint(x: x, y: sz.height * (1.0 - CGFloat(norm)))
            }

            func smoothLine(values: [Float]) -> Path {
                var p = Path()
                let pts = (0..<count).map { point(at: $0, db: values[$0]) }
                p.move(to: pts[0])
                for i in 1..<pts.count {
                    let prev = pts[i - 1]
                    let curr = pts[i]
                    let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                    p.addQuadCurve(to: mid, control: prev)
                }
                if let last = pts.last {
                    p.addLine(to: last)
                }
                return p
            }

            // Peak-hold ghost line (renders only when meaningful energy exists)
            let peakMax = peakHoldDb.prefix(count).max() ?? -96
            if peakMax > minDisplayDb + 2.0 {
                let paddedPeaks = (0..<count).map { i in i < peakHoldDb.count ? peakHoldDb[i] : minDisplayDb }
                let ghostPath = smoothLine(values: paddedPeaks)
                ctx.stroke(
                    ghostPath,
                    with: .color(Theme.silver.opacity(0.28)),
                    style: StrokeStyle(lineWidth: 1.0, lineCap: .round, lineJoin: .round)
                )
            }

            // Main smooth live spectrum fill + silver contour
            let linePath = smoothLine(values: spectrumDb)
            var fillPath = linePath
            fillPath.addLine(to: CGPoint(x: sz.width, y: sz.height))
            fillPath.addLine(to: CGPoint(x: 0, y: sz.height))
            fillPath.closeSubpath()

            ctx.fill(
                fillPath,
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: Theme.silver.opacity(0.18), location: 0.0),
                        .init(color: Theme.silver.opacity(0.02), location: 1.0)
                    ]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: sz.height)
                )
            )
            ctx.stroke(
                linePath,
                with: .color(Theme.silver.opacity(0.55)),
                style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
            )
        }
        .onChange(of: spectrumDb) { _, next in
            if peakHoldDb.count != next.count {
                peakHoldDb = next
                return
            }
            var updated = peakHoldDb
            for i in 0..<next.count {
                let v = next[i]
                if v >= updated[i] {
                    updated[i] = v
                } else {
                    updated[i] = max(v, updated[i] - 0.45)
                }
            }
            peakHoldDb = updated
        }
        .allowsHitTesting(false)
    }
}

/// GarageBand / Logic-style Spectrum & 4-Band Parametric EQ with true sampleRate curve
public struct SpectrumEQView: View {
    @Binding var dsp: DSPSettingsModel
    let meters: MeterBus
    let channelID: String
    let sampleRate: Double
    let height: CGFloat
    let selectedBandIndex: Binding<Int>?
    let onCommit: () -> Void

    @StateObject private var dragState = EQDragState()

    private let minFreq: Float = 20.0
    private let maxFreq: Float = 20000.0
    private let minGainDb: Float = -18.0
    private let maxGainDb: Float = 18.0

    private let fullGridFreqs: [Float] = [50, 100, 200, 500, 1000, 2000, 5000, 10000]
    private let compactGridFreqs: [Float] = [50, 200, 1000, 5000, 10000]

    public init(
        dsp: Binding<DSPSettingsModel>,
        meters: MeterBus,
        channelID: String,
        sampleRate: Double = 48000,
        height: CGFloat = 215,
        selectedBandIndex: Binding<Int>? = nil,
        onCommit: @escaping () -> Void
    ) {
        self._dsp = dsp
        self.meters = meters
        self.channelID = channelID
        self.sampleRate = sampleRate > 8000 ? sampleRate : 48000
        self.height = height
        self.selectedBandIndex = selectedBandIndex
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
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack {
            Theme.recessedTrack

            LiveFFTCanvas(meters: meters, channelID: channelID)

            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    Canvas { ctx, sz in
                        let gridFreqs = sz.width < 480 ? compactGridFreqs : fullGridFreqs
                        for gf in gridFreqs {
                            let x = xForFreq(gf, width: sz.width)
                            var p = Path()
                            p.move(to: CGPoint(x: x, y: 0))
                            p.addLine(to: CGPoint(x: x, y: sz.height))
                            ctx.stroke(p, with: .color(Theme.hairline.opacity(0.6)), lineWidth: 0.5)

                            let label = gf >= 1000 ? "\(Int(gf / 1000))k" : "\(Int(gf))"
                            ctx.draw(
                                Text(label).font(.system(size: 10, design: .monospaced)).foregroundColor(Theme.text2),
                                at: CGPoint(x: x + 3, y: sz.height - 10),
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
                                with: .color(gdb == 0 ? Theme.text2.opacity(0.5) : Theme.hairline.opacity(0.4)),
                                lineWidth: gdb == 0 ? 1.0 : 0.5
                            )
                        }

                        var cParams = dsp.toCParams()
                        var curve = Path()
                        var fillCurve = Path()
                        let zeroY = yForGain(0, height: sz.height)
                        let steps = 180

                        for i in 0...steps {
                            let x = (CGFloat(i) / CGFloat(steps)) * sz.width
                            let f = freqForX(x, width: sz.width)
                            let db = vox_dsp_eq_magnitude_db(&cParams, sampleRate, f)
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

                        ctx.fill(fillCurve, with: .color(Theme.accent.opacity(dsp.bypassAll ? 0.03 : 0.08)))
                        ctx.stroke(
                            curve,
                            with: .color(dsp.bypassAll ? Theme.text2 : Theme.accent),
                            style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
                        )

                        if dsp.hpfEnabled && !dsp.bypassAll {
                            let hx = xForFreq(dsp.hpfFreqHz, width: sz.width)
                            var hp = Path()
                            hp.move(to: CGPoint(x: hx, y: 0))
                            hp.addLine(to: CGPoint(x: hx, y: sz.height))
                            ctx.stroke(hp, with: .color(Theme.text1.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        }
                    }

                    ForEach(0..<min(4, dsp.eqBands.count), id: \.self) { idx in
                        let band = dsp.eqBands[idx]
                        let x = xForFreq(band.freqHz, width: size.width)
                        let y = yForGain(band.gainDb, height: size.height)
                        let isDragging = dragState.draggingBand == idx
                        let isHighlighted = (selectedBandIndex?.wrappedValue == idx)
                        let nodeDimmed = dsp.bypassAll || !dsp.eqEnabled || !band.enabled

                        ZStack {
                            if isHighlighted && !nodeDimmed {
                                Circle()
                                    .stroke(Theme.accent.opacity(0.65), lineWidth: 1.5)
                                    .frame(width: 20, height: 20)
                            }
                            Circle()
                                .fill(!nodeDimmed ? (isDragging ? Color.white : Theme.accent) : Theme.controlSurface)
                                .frame(width: isDragging ? 15 : 12, height: isDragging ? 15 : 12)
                                .overlay(
                                    Circle().stroke(
                                        !nodeDimmed ? (isDragging ? Theme.accent : Theme.windowBg) : Theme.silver.opacity(0.55),
                                        lineWidth: isDragging ? 2.0 : 1.5
                                    )
                                )
                        }
                        .opacity(nodeDimmed ? 0.55 : 1.0)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                        .position(x: x, y: y)
                        .help("\(band.name) — Drag to adjust frequency & gain · Click for Q & filter type · Double-click to reset to 0 dB")
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    dragState.draggingBand = idx
                                    selectedBandIndex?.wrappedValue = idx
                                    var updated = dsp
                                    updated.eqEnabled = true
                                    updated.eqBands[idx].enabled = true
                                    updated.eqBands[idx].freqHz = max(30, min(18000, freqForX(val.location.x, width: size.width)))
                                    updated.eqBands[idx].gainDb = max(-15, min(15, gainForY(val.location.y, height: size.height)))
                                    dsp = updated
                                    onCommit()
                                }
                                .onEnded { val in
                                    let moved = hypot(val.translation.width, val.translation.height)
                                    dragState.draggingBand = nil
                                    selectedBandIndex?.wrappedValue = idx
                                    if moved < 4 {
                                        dragState.selectedBand = idx
                                    }
                                    onCommit()
                                }
                        )
                        .onTapGesture(count: 2) {
                            var updated = dsp
                            updated.eqBands[idx].gainDb = 0
                            dsp = updated
                            onCommit()
                        }
                        .popover(
                            isPresented: Binding(
                                get: { dragState.selectedBand == idx },
                                set: { if !$0 && dragState.selectedBand == idx { dragState.selectedBand = nil } }
                            ),
                            arrowEdge: .top
                        ) {
                            bandEditorPopover(idx: idx, color: Theme.accent)
                        }
                    }

                    if let idx = dragState.draggingBand, idx < dsp.eqBands.count {
                        let b = dsp.eqBands[idx]
                        let freqStr = b.freqHz >= 1000 ? String(format: "%.2f kHz", b.freqHz / 1000) : String(format: "%.0f Hz", b.freqHz)
                        Text("\(b.name)  \(freqStr)  \(String(format: "%+.1f dB", b.gainDb))")
                            .font(Theme.mono11)
                            .foregroundColor(Theme.text0)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Theme.raisedSurface.opacity(0.95), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.accent.opacity(0.65), lineWidth: 1))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .padding(10)
                    }
                }
            }
        }
        .frame(height: height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.75))
    }

    private func bandEditorPopover(idx: Int, color: Color) -> some View {
        let b = dsp.eqBands[idx]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(b.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.text0)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { dsp.eqBands[idx].enabled },
                    set: { dsp.eqBands[idx].enabled = $0; onCommit() }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            }

            StudioSliderRow(
                label: "Frequency",
                value: Binding(
                    get: { dsp.eqBands[idx].freqHz },
                    set: { dsp.eqBands[idx].freqHz = $0; onCommit() }
                ),
                range: 30...18000,
                unit: " Hz",
                decimals: 0,
                accent: color
            )
            StudioSliderRow(
                label: "Gain",
                value: Binding(
                    get: { dsp.eqBands[idx].gainDb },
                    set: { dsp.eqBands[idx].gainDb = $0; onCommit() }
                ),
                range: -15...15,
                unit: " dB",
                decimals: 1,
                accent: color
            )
            StudioSliderRow(
                label: "Q",
                value: Binding(
                    get: { dsp.eqBands[idx].q },
                    set: { dsp.eqBands[idx].q = $0; onCommit() }
                ),
                range: 0.3...4.0,
                unit: "",
                decimals: 2,
                accent: color
            )
            Picker("Type", selection: Binding(
                get: { dsp.eqBands[idx].type },
                set: { dsp.eqBands[idx].type = $0; onCommit() }
            )) {
                ForEach([EQBandTypeModel.lowShelf, .peak, .highShelf], id: \.self) { t in
                    Text(t.label).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 240)
        .background(Theme.raisedSurface)
    }
}
