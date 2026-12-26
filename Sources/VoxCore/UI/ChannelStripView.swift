import SwiftUI

private final class StripUIState: ObservableObject {
    @Published var activeBus: BusID = .monitor
}

private struct ChannelLiveLED: View {
    @ObservedObject var meters: MeterBus
    let channelID: String

    var body: some View {
        let m = meters.channelMeters[channelID] ?? MeterData()
        StereoLEDMeter(
            peakL: m.outputPeakL,
            peakR: m.outputPeakR,
            rmsL: m.rmsL,
            rmsR: m.rmsR,
            segments: 22
        )
    }
}

private struct ChannelLiveLUFS: View {
    @ObservedObject var meters: MeterBus
    let channelID: String

    var body: some View {
        let lufs = (meters.channelMeters[channelID] ?? MeterData()).lufs
        Text(lufs <= -69 ? "--" : String(format: "%.0f", lufs))
            .font(.system(size: 8, design: .monospaced))
            .foregroundColor(Theme.text2)
            .monospacedDigit()
            .frame(width: 24, alignment: .trailing)
    }
}

/// Vertical Wave-Link-style mixer channel strip with independent Monitor / Stream / MicFX routing
public struct ChannelStripView: View {
    @Binding var channel: ChannelModel
    let meters: MeterBus
    let isSelected: Bool
    let errorMessage: String?
    let onSelect: () -> Void
    let onChange: () -> Void
    let onDelete: (() -> Void)?

    @StateObject private var ui = StripUIState()

    public var body: some View {
        let accent = Color(hexString: channel.accentHex)

        VStack(spacing: 8) {
            // Header
            HStack(spacing: 4) {
                Image(systemName: channel.sfSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(accent)
                Text(channel.name)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Theme.text0)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let onDelete = onDelete {
                    Button(action: onDelete) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(Theme.text2)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Source sub-badge
            HStack(spacing: 4) {
                Circle()
                    .fill(errorMessage == nil ? Theme.emerald : Theme.amber)
                    .frame(width: 5, height: 5)
                Text(sourceTag)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(errorMessage == nil ? Theme.text2 : Theme.amber)
                    .lineLimit(1)
                Spacer()
            }
            .help(errorMessage ?? "Audio source active")

            // Bus selector tabs (MON / STR / MFX)
            HStack(spacing: 2) {
                ForEach(BusID.allCases) { bus in
                    let muted = channel.isMuted(for: bus)
                    Button(action: { ui.activeBus = bus }) {
                        Text(bus.shortLabel)
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(ui.activeBus == bus ? Theme.bg0 : (muted ? Theme.coral : Theme.text1))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 3)
                            .background(ui.activeBus == bus ? accent : Theme.bg0)
                            .cornerRadius(4)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Fader + isolated 24fps Stereo LED Meter
            HStack(spacing: 10) {
                VerticalStudioFader(
                    value: Binding(
                        get: { channel.volume(for: ui.activeBus) },
                        set: {
                            channel.setVolume($0, for: ui.activeBus)
                            onChange()
                        }
                    ),
                    accent: channel.isMuted(for: ui.activeBus) ? Theme.text2 : accent
                )
                .frame(width: 28)

                ChannelLiveLED(meters: meters, channelID: channel.id)
                    .frame(width: 14)
            }
            .frame(height: 156)

            // Volume dB readout + Link button
            HStack {
                Text(volumeLabel(channel.volume(for: ui.activeBus)))
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text1)
                    .monospacedDigit()
                Spacer()
                Button(action: {
                    channel.linkMonitorStream.toggle()
                    onChange()
                }) {
                    Image(systemName: channel.linkMonitorStream ? "link" : "link.badge.plus")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(channel.linkMonitorStream ? Theme.cyan : Theme.text2)
                }
                .buttonStyle(.plain)
                .help("Link Monitor & Stream volumes")
            }

            // Mute / Solo
            HStack(spacing: 4) {
                let isMuted = channel.isMuted(for: ui.activeBus)
                Button(action: {
                    channel.setMuted(!isMuted, for: ui.activeBus)
                    onChange()
                }) {
                    Text("M")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(isMuted ? Theme.bg0 : Theme.text1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(isMuted ? Theme.coral : Theme.bg0)
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)

                Button(action: {
                    channel.solo.toggle()
                    onChange()
                }) {
                    Text("S")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(channel.solo ? Theme.bg0 : Theme.text1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(channel.solo ? Theme.amber : Theme.bg0)
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
            }

            // Status pills (Tap mode / ANE + FX count + LUFS)
            HStack(spacing: 4) {
                if ui.activeBus == .monitor && channel.kind.isHardware {
                    Text(channel.monitorTapMode.shortLabel)
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundColor(channel.monitorTapMode == .full ? Theme.amber : Theme.cyan)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background((channel.monitorTapMode == .full ? Theme.amber : Theme.cyan).opacity(0.16))
                        .cornerRadius(3)
                } else if channel.voiceIsolationEnabled {
                    Text("ANE")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundColor(Theme.violet)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Theme.violet.opacity(0.16))
                        .cornerRadius(3)
                }
                Text("FX \(channel.fxSlots.filter { !$0.bypassed }.count)")
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.text2)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Theme.bg0)
                    .cornerRadius(3)
                Spacer()
                ChannelLiveLUFS(meters: meters, channelID: channel.id)
            }
        }
        .padding(9)
        .frame(width: 118)
        .background(isSelected ? Theme.bg2 : Theme.bg1)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected ? accent : Theme.hairline, lineWidth: isSelected ? 1.5 : 1)
        )
        .cornerRadius(10)
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
    }

    private var sourceTag: String {
        switch channel.kind {
        case .hardwareInput(_, let mode): return mode.shortName
        case .appTap(_, _): return errorMessage == nil ? "TAP" : "IDLE"
        }
    }

    private func volumeLabel(_ v: Float) -> String {
        if v <= 0.001 { return "-∞ dB" }
        let db = 20.0 * log10f(v)
        return String(format: "%+.1f", db)
    }
}

/// Custom draggable vertical hardware console fader
public struct VerticalStudioFader: View {
    @Binding var value: Float // 0.0 ... 1.5 (unity = 1.0)
    let accent: Color

    public var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let w = geo.size.width
            let norm = CGFloat(max(0, min(1, value / 1.5)))
            let thumbY = h * (1.0 - norm)
            let unityY = h * (1.0 - CGFloat(1.0 / 1.5))

            ZStack {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.bg0)
                    .frame(width: 5)

                Rectangle()
                    .fill(Theme.text2.opacity(0.6))
                    .frame(width: 14, height: 1)
                    .position(x: w / 2, y: unityY)

                RoundedRectangle(cornerRadius: 2)
                    .fill(accent.opacity(0.8))
                    .frame(width: 5, height: max(0, h - thumbY))
                    .position(x: w / 2, y: thumbY + (h - thumbY) / 2)

                RoundedRectangle(cornerRadius: 3)
                    .fill(Theme.bg3)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.text1.opacity(0.6), lineWidth: 1))
                    .overlay(Rectangle().fill(accent).frame(width: 14, height: 2))
                    .frame(width: 22, height: 12)
                    .position(x: w / 2, y: max(6, min(h - 6, thumbY)))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let frac = Float(1.0 - max(0, min(1, g.location.y / max(1, h))))
                        value = frac * 1.5
                    }
            )
            .onTapGesture(count: 2) {
                value = 1.0
            }
        }
    }
}

private struct BusLiveLED: View {
    @ObservedObject var meters: MeterBus
    let bus: BusID

    var body: some View {
        let m = meters.busMeters[bus] ?? MeterData()
        StereoLEDMeter(
            peakL: m.outputPeakL,
            peakR: m.outputPeakR,
            rmsL: m.rmsL,
            rmsR: m.rmsR,
            segments: 12
        )
    }
}

/// Compact Master Bus Output Strip (Monitor / Stream / MicFX)
public struct MasterBusCard: View {
    let title: String
    let subtitle: String
    let accent: Color
    let active: Bool
    let bus: BusID
    @Binding var volume: Float
    @Binding var muted: Bool
    let meters: MeterBus
    let onChange: () -> Void

    public var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(active ? accent : Theme.text2.opacity(0.4))
                        .frame(width: 6, height: 6)
                    Text(title)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Theme.text0)
                    Spacer()
                    Button(action: { muted.toggle(); onChange() }) {
                        Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 10))
                            .foregroundColor(muted ? Theme.coral : Theme.text1)
                    }
                    .buttonStyle(.plain)
                }
                Text(subtitle)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(Theme.text2)
                    .lineLimit(1)
                Slider(
                    value: Binding(get: { Double(volume) }, set: { volume = Float($0); onChange() }),
                    in: 0...1.5
                )
                .tint(muted ? Theme.text2 : accent)
                .controlSize(.mini)
            }

            BusLiveLED(meters: meters, bus: bus)
                .frame(width: 10, height: 46)
        }
        .padding(8)
        .background(Theme.bg2)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline, lineWidth: 1))
        .cornerRadius(8)
    }
}
