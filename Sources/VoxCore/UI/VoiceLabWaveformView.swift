import SwiftUI

/// Isolated 24fps live scrolling waveform shown during active Voice Lab recording.
public struct LiveRecordingWaveformView: View {
    @ObservedObject var telemetry: VoiceLabTelemetry

    public init(telemetry: VoiceLabTelemetry) {
        self.telemetry = telemetry
    }

    public var body: some View {
        VStack(spacing: 8) {
            WaveformLane(
                label: "RAW",
                accent: Theme.silver,
                buckets: telemetry.liveRawWaveform,
                progress: telemetry.recordProgress,
                badge: String(format: "%.1fs", telemetry.recordElapsedSeconds)
            )
            WaveformLane(
                label: "PROCESSED",
                accent: Theme.emerald,
                buckets: telemetry.liveProcWaveform,
                progress: telemetry.recordProgress,
                badge: "LIVE"
            )
        }
    }

    private struct WaveformLane: View {
        let label: String
        let accent: Color
        let buckets: [WaveformBucket]
        let progress: Double
        let badge: String

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            ZStack(alignment: .topLeading) {
                Theme.recessedTrack
                WaveformCanvas(buckets: buckets, color: accent)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)

                GeometryReader { geo in
                    let x = max(2, min(geo.size.width - 2, geo.size.width * CGFloat(progress)))
                    Rectangle()
                        .fill(Theme.coral)
                        .frame(width: 1.5, height: geo.size.height)
                        .position(x: x, y: geo.size.height * 0.5)
                }
                .allowsHitTesting(false)

                HStack(spacing: 6) {
                    Circle().fill(Theme.coral).frame(width: 6, height: 6)
                    Text(label)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(Theme.text1)
                    Text(badge)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(accent)
                        .monospacedDigit()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .frame(height: 80)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.75))
        }
    }
}

/// Pure-Canvas stereo amplitude envelope renderer (zero layout invalidation)
public struct WaveformCanvas: View {
    let buckets: [WaveformBucket]
    let color: Color

    public init(buckets: [WaveformBucket], color: Color) {
        self.buckets = buckets
        self.color = color
    }

    public var body: some View {
        Canvas { ctx, size in
            let midY = size.height * 0.5
            let centerLine = Path { p in
                p.move(to: CGPoint(x: 0, y: midY))
                p.addLine(to: CGPoint(x: size.width, y: midY))
            }
            ctx.stroke(centerLine, with: .color(Color.white.opacity(0.06)), lineWidth: 0.5)

            guard !buckets.isEmpty else { return }
            let count = buckets.count
            let stepW = size.width / CGFloat(count)
            let barW = max(1.2, stepW * 0.72)

            for i in 0..<count {
                let b = buckets[i]
                let peak = max(abs(b.min), abs(b.max))
                guard peak > 0.0005 else { continue }
                let x = CGFloat(i) * stepW + (stepW - barW) * 0.5
                let topH = CGFloat(min(1.0, abs(b.max))) * (midY - 2)
                let botH = CGFloat(min(1.0, abs(b.min))) * (midY - 2)
                let peakRect = CGRect(x: x, y: midY - max(1, topH), width: barW, height: max(2, topH + botH))
                ctx.fill(Path(roundedRect: peakRect, cornerRadius: barW * 0.5), with: .color(color.opacity(0.45)))

                let rmsH = CGFloat(min(1.0, b.rms)) * (midY - 2)
                if rmsH > 0.8 {
                    let rmsRect = CGRect(x: x, y: midY - rmsH, width: barW, height: rmsH * 2)
                    ctx.fill(Path(roundedRect: rmsRect, cornerRadius: barW * 0.5), with: .color(color.opacity(0.95)))
                }
            }
        }
    }
}

/// Isolated 24fps playhead + loop region overlay so dragging/playback never redraws waveform geometry
private struct WaveformPlayheadOverlay: View {
    @ObservedObject var telemetry: VoiceLabTelemetry
    let isPlaying: Bool
    let loopEnabled: Bool
    let loopStart: Double
    let loopEnd: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .leading) {
                if loopEnabled && (loopStart > 0.005 || loopEnd < 0.995) {
                    let lx = w * CGFloat(loopStart)
                    let lw = max(4, w * CGFloat(loopEnd - loopStart))
                    Rectangle()
                        .fill(Theme.cyan.opacity(0.08))
                        .frame(width: lw, height: h)
                        .position(x: lx + lw * 0.5, y: h * 0.5)
                    Rectangle()
                        .fill(Theme.cyan.opacity(0.55))
                        .frame(width: 1.5, height: h)
                        .position(x: lx, y: h * 0.5)
                    Rectangle()
                        .fill(Theme.cyan.opacity(0.55))
                        .frame(width: 1.5, height: h)
                        .position(x: lx + lw, y: h * 0.5)
                }

                let px = max(1, min(w - 1, w * CGFloat(telemetry.playbackProgress)))
                if isPlaying || telemetry.playbackProgress > 0.002 {
                    Rectangle()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: 1.5, height: h)
                        .position(x: px, y: h * 0.5)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Scrubbable static waveform lane for saved Raw, saved Processed, or live Audition preview
public struct ScrubbableWaveformLane: View {
    let label: String
    let accent: Color
    let buckets: [WaveformBucket]
    let badgeText: String?
    let telemetry: VoiceLabTelemetry
    let isPlaying: Bool
    let loopEnabled: Bool
    let loopStart: Double
    let loopEnd: Double
    let onSeek: (Double) -> Void

    public init(
        label: String,
        accent: Color,
        buckets: [WaveformBucket],
        badgeText: String? = nil,
        telemetry: VoiceLabTelemetry,
        isPlaying: Bool,
        loopEnabled: Bool,
        loopStart: Double,
        loopEnd: Double,
        onSeek: @escaping (Double) -> Void
    ) {
        self.label = label
        self.accent = accent
        self.buckets = buckets
        self.badgeText = badgeText
        self.telemetry = telemetry
        self.isPlaying = isPlaying
        self.loopEnabled = loopEnabled
        self.loopStart = loopStart
        self.loopEnd = loopEnd
        self.onSeek = onSeek
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Theme.recessedTrack

                WaveformCanvas(buckets: buckets, color: accent)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)

                WaveformPlayheadOverlay(
                    telemetry: telemetry,
                    isPlaying: isPlaying,
                    loopEnabled: loopEnabled,
                    loopStart: loopStart,
                    loopEnd: loopEnd
                )

                HStack(spacing: 6) {
                    Text(label)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(accent)
                    if let badge = badgeText, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(Theme.text0)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(accent.opacity(0.18), in: Capsule())
                    }
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }
            .contentShape(shape)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let frac = max(0.0, min(1.0, Double(g.location.x / max(1, geo.size.width))))
                        onSeek(frac)
                    }
            )
        }
        .frame(height: 70)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.75))
        .help("Click or drag anywhere along the \(label.lowercased()) waveform to scrub playback")
    }
}
