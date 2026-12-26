import SwiftUI
import AppKit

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
            segments: 32
        )
    }
}

private struct ChannelLiveLUFS: View {
    @ObservedObject var meters: MeterBus
    let channelID: String

    var body: some View {
        let lufs = (meters.channelMeters[channelID] ?? MeterData()).lufs
        Text(lufs <= -69 ? "--" : String(format: "%.0f", lufs))
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .foregroundColor(Theme.text2)
            .monospacedDigit()
            .frame(width: 28, alignment: .center)
    }
}

/// Iconic Wave Link-style Dual-Mix Channel Strip (Headphones Monitor + Stream Output side by side)
public struct ChannelStripView: View {
    @Binding var channel: ChannelModel
    let meters: MeterBus
    let isSelected: Bool
    let errorMessage: String?
    let latencyMs: Double
    let skippedPlugins: [String]
    let onSelect: () -> Void
    let onChange: () -> Void
    let onDelete: (() -> Void)?
    let onUpdateAppGroup: (([TappedApp], String) -> Void)?

    @State private var showRoutingPopover: Bool = false
    @State private var showAppGroupPopover: Bool = false

    public init(
        channel: Binding<ChannelModel>,
        meters: MeterBus,
        isSelected: Bool,
        errorMessage: String?,
        latencyMs: Double = 0,
        skippedPlugins: [String] = [],
        onSelect: @escaping () -> Void,
        onChange: @escaping () -> Void,
        onDelete: (() -> Void)?,
        onUpdateAppGroup: (([TappedApp], String) -> Void)? = nil
    ) {
        self._channel = channel
        self.meters = meters
        self.isSelected = isSelected
        self.errorMessage = errorMessage
        self.latencyMs = latencyMs
        self.skippedPlugins = skippedPlugins
        self.onSelect = onSelect
        self.onChange = onChange
        self.onDelete = onDelete
        self.onUpdateAppGroup = onUpdateAppGroup
    }

    public var body: some View {
        let accent = Color(hexString: channel.accentHex)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        VStack(spacing: 8) {
            // 36pt Header
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if channel.kind.isHardware {
                        let micProfile = MicrophoneLibrary.profile(id: channel.micProfileID)
                        MicThumbnailView(profile: micProfile, size: 22, cornerRadius: 6)
                    } else {
                        AppIconStackView(
                            apps: channel.kind.tappedApps,
                            size: 20,
                            fallbackSymbol: channel.sfSymbol,
                            accent: accent
                        )
                    }
                    Text(channel.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Theme.text0)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if let onDelete = onDelete {
                        Button(action: onDelete) {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(Theme.text2)
                        }
                        .buttonStyle(.plain)
                        .help("Remove app channel")
                    } else if errorMessage != nil {
                        Circle()
                            .fill(Theme.amber)
                            .frame(width: 6, height: 6)
                            .help(errorMessage ?? "Channel warning")
                    }
                }
                HStack(spacing: 4) {
                    Circle()
                        .fill(errorMessage == nil ? Theme.emerald : Theme.amber)
                        .frame(width: 5, height: 5)
                    Text(sourceTag)
                        .font(.system(size: 10, weight: .regular))
                        .foregroundColor(errorMessage == nil ? Theme.text2 : Theme.amber)
                        .lineLimit(1)
                    Spacer()
                }
            }
            .frame(height: 36)

            // Dual Mix Header Row: Headphones | Link | Stream
            HStack(spacing: 0) {
                Image(systemName: "headphones")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(channel.mutedMonitor ? Theme.coral : Theme.cyan)
                    .frame(width: 52)
                Button(action: {
                    channel.setLinkMonitorStream(!channel.linkMonitorStream)
                    onChange()
                }) {
                    Image(systemName: channel.linkMonitorStream ? "link" : "link.badge.plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(channel.linkMonitorStream ? Theme.cyan : Theme.text2)
                        .frame(width: 24, height: 20)
                        .background(
                            channel.linkMonitorStream ? Theme.cyan.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .frame(width: 32)
                .help(linkTooltip)

                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(channel.mutedStream ? Theme.coral : Theme.violet)
                    .frame(width: 52)
            }

            // Dual Faders + Center 32-seg Stereo LED Meter
            HStack(spacing: 0) {
                VerticalStudioFader(
                    value: Binding(
                        get: { channel.volume(for: .monitor) },
                        set: {
                            channel.setVolume($0, for: .monitor)
                            onChange()
                        }
                    ),
                    accent: channel.mutedMonitor ? Theme.text2 : Theme.cyan
                )
                .frame(width: 52)

                ChannelLiveLED(meters: meters, channelID: channel.id)
                    .frame(width: 14)
                    .frame(width: 32)

                VerticalStudioFader(
                    value: Binding(
                        get: { channel.volume(for: .stream) },
                        set: {
                            channel.setVolume($0, for: .stream)
                            onChange()
                        }
                    ),
                    accent: channel.mutedStream ? Theme.text2 : Theme.violet
                )
                .frame(width: 52)
            }
            .frame(minHeight: 220, maxHeight: .infinity)

            // dB Readouts + LUFS
            HStack(spacing: 0) {
                Text(volumeLabel(channel.monitorVolume))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(channel.mutedMonitor ? Theme.text2 : Theme.text1)
                    .monospacedDigit()
                    .frame(width: 52)

                ChannelLiveLUFS(meters: meters, channelID: channel.id)
                    .frame(width: 32)

                Text(volumeLabel(channel.streamVolume))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(channel.mutedStream ? Theme.text2 : Theme.text1)
                    .monospacedDigit()
                    .frame(width: 52)
            }

            // Independent Mute / Solo Buttons (44 x 30 pt targets)
            HStack(spacing: 4) {
                Button(action: {
                    channel.mutedMonitor.toggle()
                    onChange()
                }) {
                    Image(systemName: channel.mutedMonitor ? "speaker.slash.fill" : "headphones")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(channel.mutedMonitor ? Theme.coral : Theme.cyan)
                        .frame(width: 44, height: 30)
                        .background(
                            channel.mutedMonitor ? Theme.coral.opacity(0.18) : Theme.controlSurface,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help("Mute Headphones (Monitor)")

                Button(action: {
                    channel.solo.toggle()
                    onChange()
                }) {
                    Text("S")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(channel.solo ? Theme.windowBg : Theme.text2)
                        .frame(width: 30, height: 30)
                        .background(
                            channel.solo ? Theme.amber : Theme.controlSurface,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help("Solo channel")

                Button(action: {
                    channel.mutedStream.toggle()
                    onChange()
                }) {
                    Image(systemName: channel.mutedStream ? "speaker.slash.fill" : "dot.radiowaves.left.and.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(channel.mutedStream ? Theme.coral : Theme.violet)
                        .frame(width: 44, height: 30)
                        .background(
                            channel.mutedStream ? Theme.coral.opacity(0.18) : Theme.controlSurface,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help("Mute Stream output")
            }

            Divider()
                .overlay(Theme.hairline)

            // Compact Footer: Tap Mode (hardware) or FX count + MicFX Bus Popover
            HStack(spacing: 6) {
                if channel.kind.isHardware {
                    Menu {
                        ForEach(MonitorTapMode.allCases) { mode in
                            Button {
                                channel.monitorTapMode = mode
                                onChange()
                            } label: {
                                if channel.monitorTapMode == mode {
                                    Label(mode.label, systemImage: "checkmark")
                                } else {
                                    Text(mode.label)
                                }
                            }
                        }
                        Divider()
                        Text(String(format: "Monitor latency: %.1f ms", latencyMs))
                        if !skippedPlugins.isEmpty {
                            Text("Skips: \(skippedPlugins.joined(separator: ", "))")
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(tapButtonLabel(channel.monitorTapMode))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                        }
                        .foregroundColor(channel.monitorTapMode == .full ? Theme.amber : Theme.cyan)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Theme.controlSurface, in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                } else {
                    let apps = channel.kind.tappedApps
                    let activeFX = channel.fxSlots.filter { !$0.bypassed }.count
                    Button {
                        showAppGroupPopover.toggle()
                    } label: {
                        HStack(spacing: 3) {
                            Text(apps.count > 1 ? "\(apps.count) Apps" : (activeFX > 0 ? "FX \(activeFX)" : "1 App"))
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 7.5, weight: .semibold))
                        }
                        .foregroundColor(apps.count > 1 ? Theme.cyan : Theme.text2)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Theme.controlSurface.opacity(0.75), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Edit apps captured in this channel")
                    .popover(isPresented: $showAppGroupPopover, arrowEdge: .bottom) {
                        AppGroupEditorPopover(
                            channelName: channel.name,
                            initialApps: apps,
                            onSave: { newApps, newName in
                                onUpdateAppGroup?(newApps, newName)
                                showAppGroupPopover = false
                            }
                        )
                    }
                }

                Spacer()

                Button {
                    showRoutingPopover.toggle()
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(channel.mutedMicFX ? Theme.coral : Theme.text1)
                        .frame(width: 24, height: 22)
                        .background(Theme.controlSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("MicFX Bus Routing")
                .popover(isPresented: $showRoutingPopover, arrowEdge: .bottom) {
                    micFXRoutingPopover
                }
            }
        }
        .padding(10)
        .frame(width: 156)
        .frame(maxHeight: .infinity)
        .background {
            shape.fill(Theme.raisedSurface)
            if isSelected {
                shape.fill(accent.opacity(0.05))
            }
        }
        .overlay {
            shape.strokeBorder(isSelected ? accent : Theme.hairline, lineWidth: isSelected ? 1.5 : 0.75)
        }
        .contentShape(shape)
        .onTapGesture { onSelect() }
    }

    private var micFXRoutingPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "waveform.badge.mic")
                    .foregroundColor(Theme.emerald)
                Text("VoxCore MicFX Send")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.text0)
                Spacer()
                Button {
                    channel.mutedMicFX.toggle()
                    onChange()
                } label: {
                    Image(systemName: channel.mutedMicFX ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11))
                        .foregroundColor(channel.mutedMicFX ? Theme.coral : Theme.emerald)
                }
                .buttonStyle(.plain)
            }

            StudioSliderRow(
                label: "Send Level",
                value: Binding(
                    get: { channel.micFXVolume },
                    set: {
                        channel.setVolume($0, for: .micFX)
                        onChange()
                    }
                ),
                range: 0...1.5,
                unit: "",
                decimals: 2,
                accent: channel.mutedMicFX ? Theme.text2 : Theme.emerald
            )

            Text(volumeLabel(channel.micFXVolume) + " dB")
                .font(Theme.mono10)
                .foregroundColor(Theme.text2)
                .monospacedDigit()
        }
        .padding(12)
        .frame(width: 220)
        .background(Theme.raisedSurface)
    }

    private func tapButtonLabel(_ mode: MonitorTapMode) -> String {
        switch mode {
        case .raw: return "Raw"
        case .dspOnly: return "DSP"
        case .lowLatencyPlugins: return "Low-Lat"
        case .full: return "Full"
        }
    }

    private var linkTooltip: String {
        if channel.linkMonitorStream {
            return String(format: "Linked (Stream %+.1f dB vs Monitor) — click to unlink", channel.linkOffsetDb)
        }
        return "Link Monitor & Stream with relative dB offset"
    }

    private var sourceTag: String {
        switch channel.kind {
        case .hardwareInput(_, let mode): return mode.shortName
        case .appTap(let apps):
            if errorMessage != nil { return "Idle" }
            if apps.count > 1 { return "\(apps.count) apps" }
            return "App Tap"
        }
    }

    private func volumeLabel(_ v: Float) -> String {
        if v <= 0.001 { return "-∞" }
        let db = 20.0 * log10f(v)
        return String(format: "%+.1f", db)
    }
}

private struct AppGroupEditorPopover: View {
    @State private var name: String
    @State private var selectedIDs: Set<String>
    @State private var allApps: [RunningAudioApp] = []
    let initialApps: [TappedApp]
    let onSave: ([TappedApp], String) -> Void

    init(channelName: String, initialApps: [TappedApp], onSave: @escaping ([TappedApp], String) -> Void) {
        self._name = State(initialValue: channelName)
        self._selectedIDs = State(initialValue: Set(initialApps.map(\.bundleID)))
        self.initialApps = initialApps
        self.onSave = onSave
    }

    private var mergedApps: [RunningAudioApp] {
        var byID = Dictionary(uniqueKeysWithValues: allApps.map { ($0.bundleID, $0) })
        for app in initialApps where byID[app.bundleID] == nil {
            byID[app.bundleID] = RunningAudioApp(bundleID: app.bundleID, name: app.appName, pid: 0, isActiveAudio: false)
        }
        return byID.values.sorted { a, b in
            let sa = selectedIDs.contains(a.bundleID)
            let sb = selectedIDs.contains(b.bundleID)
            if sa != sb { return sa }
            if a.isActiveAudio != b.isActiveAudio { return a.isActiveAudio }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Edit App Group")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.text0)

            TextField("Channel Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(mergedApps) { app in
                        let checked = selectedIDs.contains(app.bundleID)
                        Button {
                            if checked && selectedIDs.count > 1 {
                                selectedIDs.remove(app.bundleID)
                            } else if !checked {
                                selectedIDs.insert(app.bundleID)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 13))
                                    .foregroundColor(checked ? Theme.cyan : Theme.text2)
                                AppIconStackView(
                                    apps: [TappedApp(bundleID: app.bundleID, appName: app.name)],
                                    size: 18
                                )
                                Text(app.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(Theme.text0)
                                    .lineLimit(1)
                                Spacer()
                                if app.isActiveAudio {
                                    Circle().fill(Theme.emerald).frame(width: 6, height: 6)
                                }
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(checked ? Theme.cyan.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 200)

            HStack {
                Text("\(selectedIDs.count) selected")
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text2)
                Spacer()
                Button("Apply") {
                    let apps = mergedApps
                        .filter { selectedIDs.contains($0.bundleID) }
                        .map { TappedApp(bundleID: $0.bundleID, appName: $0.name) }
                    onSave(apps, name.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.cyan)
                .controlSize(.small)
                .disabled(selectedIDs.isEmpty)
            }
        }
        .padding(12)
        .frame(width: 264)
        .background(Theme.raisedSurface)
        .onAppear {
            allApps = CoreAudioDevices.runningAppsForTapping()
        }
    }
}

/// GarageBand-style perceptual vertical fader (unity 0 dB at 80% travel, max +3.52 dB)
public struct VerticalStudioFader: View {
    @Binding var value: Float // 0.0 ... 1.5 (unity = 1.0)
    let accent: Color

    @State private var dragStartNorm: Double? = nil

    public init(value: Binding<Float>, accent: Color) {
        self._value = value
        self.accent = accent
    }

    /// Maps linear gain `0...1.5` into normalized fader travel `0...1` with unity `1.0` at `0.80`.
    private static func gainToNorm(_ gain: Float) -> Double {
        let g = Double(max(0.0, min(1.5, gain)))
        if g <= 1.0 {
            return pow(g, 0.5) * 0.80
        }
        return 0.80 + ((g - 1.0) / 0.5) * 0.20
    }

    private static func normToGain(_ norm: Double) -> Float {
        let n = max(0.0, min(1.0, norm))
        if n <= 0.80 {
            let t = n / 0.80
            return Float(t * t)
        }
        return Float(1.0 + ((n - 0.80) / 0.20) * 0.5)
    }

    public var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let w = geo.size.width
            let thumbH: CGFloat = 18
            let usableH = max(1, h - thumbH)
            let norm = Self.gainToNorm(value)
            let thumbCenterY = thumbH * 0.5 + usableH * CGFloat(1.0 - norm)
            let unityY = thumbH * 0.5 + usableH * CGFloat(1.0 - 0.80)

            ZStack {
                // Recessed track
                Capsule()
                    .fill(Theme.recessedTrack)
                    .frame(width: 6, height: h - 4)

                // Unity 0 dB tick
                Rectangle()
                    .fill(Theme.text2.opacity(0.65))
                    .frame(width: 22, height: 1)
                    .position(x: w / 2, y: unityY)

                // Active fill bar
                let fillH = max(0, (h - 2) - thumbCenterY)
                Capsule()
                    .fill(accent.opacity(0.88))
                    .frame(width: 6, height: fillH)
                    .position(x: w / 2, y: thumbCenterY + fillH * 0.5)

                // Machined 30 x 18 pt fader cap
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: 0x43464E), Color(hex: 0x26282E)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 30, height: thumbH)
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 1.5)
                    .overlay {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
                    }
                    .overlay {
                        Capsule()
                            .fill(accent)
                            .frame(width: 18, height: 2)
                    }
                    .position(x: w / 2, y: thumbCenterY)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let isFine = NSEvent.modifierFlags.contains(.shift)
                        if dragStartNorm == nil {
                            dragStartNorm = Self.gainToNorm(value)
                        }
                        if isFine, let start = dragStartNorm {
                            let next = start + Double(-g.translation.height) / Double(usableH * 5.0)
                            value = Self.normToGain(next)
                        } else {
                            let rawNorm = 1.0 - Double(g.location.y - thumbH * 0.5) / Double(usableH)
                            value = Self.normToGain(rawNorm)
                        }
                    }
                    .onEnded { _ in
                        dragStartNorm = nil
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
        HorizontalStereoLEDMeter(
            peakL: m.outputPeakL,
            peakR: m.outputPeakR,
            rmsL: m.rmsL,
            rmsR: m.rmsR,
            segments: 18
        )
    }
}

/// Streamlined horizontal master bus cell inside the 72pt Master Footer
public struct MasterBusFooterCell: View {
    let title: String
    let subtitle: String
    let icon: String
    let accent: Color
    let active: Bool
    let bus: BusID
    @Binding var volume: Float
    @Binding var muted: Bool
    let meters: MeterBus
    let onChange: () -> Void
    let outputDevices: [CoreAudioDeviceInfo]?
    let selectedOutputUID: String?
    let onSelectOutput: ((String) -> Void)?

    public init(
        title: String,
        subtitle: String,
        icon: String,
        accent: Color,
        active: Bool,
        bus: BusID,
        volume: Binding<Float>,
        muted: Binding<Bool>,
        meters: MeterBus,
        onChange: @escaping () -> Void,
        outputDevices: [CoreAudioDeviceInfo]? = nil,
        selectedOutputUID: String? = nil,
        onSelectOutput: ((String) -> Void)? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.accent = accent
        self.active = active
        self.bus = bus
        self._volume = volume
        self._muted = muted
        self.meters = meters
        self.onChange = onChange
        self.outputDevices = outputDevices
        self.selectedOutputUID = selectedOutputUID
        self.onSelectOutput = onSelectOutput
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Circle()
                    .fill(active ? accent : Theme.text2.opacity(0.4))
                    .frame(width: 6, height: 6)
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(muted ? Theme.coral : accent)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.text0)

                if let devices = outputDevices, let onSelect = onSelectOutput, !devices.isEmpty {
                    Menu {
                        ForEach(devices) { dev in
                            Button {
                                onSelect(dev.uid)
                            } label: {
                                if dev.uid == selectedOutputUID {
                                    Label(dev.name, systemImage: "checkmark")
                                } else {
                                    Text(dev.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(subtitle)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                        }
                        .font(.system(size: 11))
                        .foregroundColor(Theme.text1)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.text2)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(volumeDbLabel)
                    .font(Theme.mono10)
                    .foregroundColor(muted ? Theme.text2 : Theme.text1)
                    .monospacedDigit()
                    .frame(width: 46, alignment: .trailing)

                Button(action: { muted.toggle(); onChange() }) {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11))
                        .foregroundColor(muted ? Theme.coral : Theme.text1)
                        .frame(width: 26, height: 22)
                        .background(
                            muted ? Theme.coral.opacity(0.18) : Theme.controlSurface,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 10) {
                Slider(
                    value: Binding(get: { Double(volume) }, set: { volume = Float($0); onChange() }),
                    in: 0...1.5
                )
                .tint(muted ? Theme.text2 : accent)
                .controlSize(.small)

                BusLiveLED(meters: meters, bus: bus)
                    .frame(width: 108, height: 10)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var volumeDbLabel: String {
        if volume <= 0.001 { return "-∞ dB" }
        return String(format: "%+.1f dB", 20.0 * log10f(volume))
    }
}
