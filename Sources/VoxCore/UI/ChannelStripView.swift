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

private struct ChannelActivityDot: View {
    @ObservedObject var meters: MeterBus
    let channelID: String
    let hasError: Bool

    var body: some View {
        let m = meters.channelMeters[channelID] ?? MeterData()
        let activeAudio = max(m.inputPeakL, m.inputPeakR, m.outputPeakL, m.outputPeakR) > -55.0
        Circle()
            .fill(hasError ? Theme.warning : (activeAudio ? Theme.signal : Theme.text2.opacity(0.55)))
            .frame(width: 5, height: 5)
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
    let stripWidth: CGFloat
    let inputDevices: [CoreAudioDeviceInfo]
    let onSelect: () -> Void
    let onChange: (Bool) -> Void
    let onDelete: (() -> Void)?
    let onUpdateAppGroup: (([TappedApp], String) -> Void)?
    let onRename: ((String) -> Void)?
    let onResetFaders: (() -> Void)?
    let onChangeMic: (() -> Void)?

    @State private var showRoutingPopover: Bool = false
    @State private var showAppGroupPopover: Bool = false
    @State private var showRenamePopover: Bool = false
    @State private var renameDraft: String = ""

    public init(
        channel: Binding<ChannelModel>,
        meters: MeterBus,
        isSelected: Bool,
        errorMessage: String?,
        latencyMs: Double = 0,
        skippedPlugins: [String] = [],
        stripWidth: CGFloat = 138,
        inputDevices: [CoreAudioDeviceInfo] = [],
        onSelect: @escaping () -> Void,
        onChange: @escaping (Bool) -> Void,
        onDelete: (() -> Void)?,
        onUpdateAppGroup: (([TappedApp], String) -> Void)? = nil,
        onRename: ((String) -> Void)? = nil,
        onResetFaders: (() -> Void)? = nil,
        onChangeMic: (() -> Void)? = nil
    ) {
        self._channel = channel
        self.meters = meters
        self.isSelected = isSelected
        self.errorMessage = errorMessage
        self.latencyMs = latencyMs
        self.skippedPlugins = skippedPlugins
        self.stripWidth = stripWidth
        self.inputDevices = inputDevices
        self.onSelect = onSelect
        self.onChange = onChange
        self.onDelete = onDelete
        self.onUpdateAppGroup = onUpdateAppGroup
        self.onRename = onRename
        self.onResetFaders = onResetFaders
        self.onChangeMic = onChangeMic
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        VStack(spacing: 8) {
            // 36pt Header (only clicking header selects channel in Studio so dragging faders never steals focus!)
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
                            accent: Theme.text1
                        )
                    }
                    Text(channel.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Theme.text0)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if errorMessage != nil {
                        Circle()
                            .fill(Theme.warning)
                            .frame(width: 6, height: 6)
                            .help(errorMessage ?? "Channel warning")
                    }
                }
                HStack(spacing: 4) {
                    ChannelActivityDot(meters: meters, channelID: channel.id, hasError: errorMessage != nil)
                    Text(sourceTag)
                        .font(.system(size: 10, weight: .regular))
                        .foregroundColor(errorMessage == nil ? Theme.text2 : Theme.warning)
                        .lineLimit(1)
                    Spacer()
                }
            }
            .frame(height: 36)
            .contentShape(Rectangle())
            .onTapGesture { onSelect() }
            .help("Click to inspect & tune \(channel.name) in Studio")

            // Dual Mix Header Row: Headphones | Link | Stream
            HStack(spacing: 0) {
                Image(systemName: "headphones")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(channel.mutedMonitor ? Theme.danger : Theme.accent)
                    .frame(width: 44)
                    .help("Headphones (Monitor) level — only what you hear")
                Button(action: {
                    channel.setLinkMonitorStream(!channel.linkMonitorStream)
                    onChange(false)
                }) {
                    Image(systemName: channel.linkMonitorStream ? "link" : "link.badge.plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(channel.linkMonitorStream ? Theme.accent : Theme.text2)
                        .frame(width: 24, height: 20)
                        .background(
                            channel.linkMonitorStream ? Theme.accent.opacity(0.12) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .frame(width: 26)
                .help(linkTooltip)

                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(channel.mutedStream ? Theme.danger : Theme.metadata)
                    .frame(width: 44)
                    .help("Stream output level — sent to PowerWave Stream for OBS / Zoom / Discord")
            }

            // Dual Faders + Center 32-seg Stereo LED Meter
            HStack(spacing: 0) {
                VerticalStudioFader(
                    value: Binding(
                        get: { channel.volume(for: .monitor) },
                        set: {
                            channel.setVolume($0, for: .monitor)
                            onChange(true)
                        }
                    ),
                    accent: channel.mutedMonitor ? Theme.text2 : Theme.accent,
                    onEditingChanged: { editing in
                        if !editing { onChange(false) }
                    }
                )
                .frame(width: 44)
                .help("Drag to adjust Headphones (Monitor) level · Shift-drag for fine control · Double-click for 0 dB")

                ChannelLiveLED(meters: meters, channelID: channel.id)
                    .frame(width: 14)
                    .frame(width: 26)
                    .help("Live stereo peak & RMS meter")

                VerticalStudioFader(
                    value: Binding(
                        get: { channel.volume(for: .stream) },
                        set: {
                            channel.setVolume($0, for: .stream)
                            onChange(true)
                        }
                    ),
                    accent: channel.mutedStream ? Theme.text2 : Theme.metadata,
                    onEditingChanged: { editing in
                        if !editing { onChange(false) }
                    }
                )
                .frame(width: 44)
                .help("Drag to adjust Stream mix level · Shift-drag for fine control · Double-click for 0 dB")
            }
            .frame(minHeight: 220, maxHeight: .infinity)

            // dB Readouts + LUFS
            HStack(spacing: 0) {
                Text(volumeLabel(channel.monitorVolume))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(channel.mutedMonitor ? Theme.text2 : Theme.text1)
                    .monospacedDigit()
                    .frame(width: 44)
                    .help("Current Headphones (Monitor) gain in dB")

                ChannelLiveLUFS(meters: meters, channelID: channel.id)
                    .frame(width: 26)
                    .help("Momentary loudness (ITU-R BS.1770 LUFS)")

                Text(volumeLabel(channel.streamVolume))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(channel.mutedStream ? Theme.text2 : Theme.text1)
                    .monospacedDigit()
                    .frame(width: 44)
                    .help("Current Stream mix gain in dB")
            }

            // Independent Mute / Solo Buttons
            HStack(spacing: 4) {
                Button(action: {
                    channel.mutedMonitor.toggle()
                    onChange(false)
                }) {
                    Image(systemName: channel.mutedMonitor ? "speaker.slash.fill" : "headphones")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(channel.mutedMonitor ? Theme.danger : Theme.accent)
                        .frame(width: 39, height: 30)
                        .background(
                            channel.mutedMonitor ? Theme.danger.opacity(0.16) : Theme.controlSurface,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(channel.mutedMonitor ? "Unmute in your headphones (Monitor bus)" : "Mute in your headphones (Stream stays live)")

                Button(action: {
                    channel.solo.toggle()
                    onChange(false)
                }) {
                    Text("S")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(channel.solo ? Theme.windowBg : Theme.text2)
                        .frame(width: 28, height: 30)
                        .background(
                            channel.solo ? Theme.accent : Theme.controlSurface,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Solo — monitor only this channel in your headphones")

                Button(action: {
                    channel.mutedStream.toggle()
                    onChange(false)
                }) {
                    Image(systemName: channel.mutedStream ? "speaker.slash.fill" : "dot.radiowaves.left.and.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(channel.mutedStream ? Theme.danger : Theme.metadata)
                        .frame(width: 39, height: 30)
                        .background(
                            channel.mutedStream ? Theme.danger.opacity(0.16) : Theme.controlSurface,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(channel.mutedStream ? "Unmute on Stream output" : "Mute on Stream output (you still hear it)")
            }

            Divider()
                .overlay(Theme.hairline)

            // Compact Footer: Tap Mode (hardware) or App Group + MicFX Bus Popover
            HStack(spacing: 6) {
                if channel.kind.isHardware {
                    Menu {
                        ForEach(MonitorTapMode.allCases) { mode in
                            Button {
                                channel.monitorTapMode = mode
                                onChange(false)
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
                        (Text(tapButtonLabel(channel.monitorTapMode))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(Theme.metadata)
                         + Text(" ")
                         + Text(Image(systemName: "chevron.down"))
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundColor(Theme.metadata))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Theme.controlSurface, in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .focusEffectDisabled()
                    .fixedSize()
                    .help("Monitor Tap Point — choose what you hear in headphones independently of Stream/MicFX (Raw, DSP Only, ≤5ms FX, or Full)")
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
                        .foregroundColor(Theme.metadata)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Theme.controlSurface.opacity(0.75), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help("Add or remove apps combined into this channel")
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
                        .foregroundColor(channel.mutedMicFX ? Theme.danger : Theme.text1)
                        .frame(width: 24, height: 22)
                        .background(Theme.controlSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("MicFX send routing — level sent to the PowerWave MicFX virtual microphone")
                .popover(isPresented: $showRoutingPopover, arrowEdge: .bottom) {
                    micFXRoutingPopover
                }
            }
        }
        .padding(9)
        .frame(width: stripWidth)
        .frame(maxHeight: .infinity)
        .background {
            shape.fill(Theme.raisedSurface)
            if isSelected {
                shape.fill(Theme.accent.opacity(0.04))
            }
        }
        .overlay {
            shape.strokeBorder(isSelected ? Theme.accent.opacity(0.85) : Theme.hairline, lineWidth: isSelected ? 1.5 : 0.75)
        }
        .contentShape(shape)
        .popover(isPresented: $showRenamePopover, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Rename Channel")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.text0)
                TextField("Channel Name", text: $renameDraft, onCommit: {
                    let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        onRename?(trimmed)
                    }
                    showRenamePopover = false
                })
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                HStack {
                    Spacer()
                    Button("Save") {
                        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            onRename?(trimmed)
                        }
                        showRenamePopover = false
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .controlSize(.small)
                    .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(12)
            .background(Theme.raisedSurface)
        }
        .contextMenu {
            if channel.kind.isHardware {
                Button("Change Mic…") {
                    onSelect()
                    onChangeMic?()
                }
                Button("Rename…") {
                    renameDraft = channel.name
                    showRenamePopover = true
                }
                if case .hardwareInput(let uid, let inputMode) = channel.kind {
                    Menu("Input") {
                        if !inputDevices.isEmpty {
                            ForEach(inputDevices) { dev in
                                Button {
                                    channel.kind = .hardwareInput(deviceUID: dev.uid, inputMode: inputMode)
                                    onChange(false)
                                } label: {
                                    if dev.uid == uid {
                                        Label(dev.name, systemImage: "checkmark")
                                    } else {
                                        Text(dev.name)
                                    }
                                }
                            }
                            Divider()
                        }
                        ForEach(HardwareInputMode.allCases) { m in
                            Button {
                                channel.kind = .hardwareInput(deviceUID: uid, inputMode: m)
                                onChange(false)
                            } label: {
                                if m == inputMode {
                                    Label(m.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(m.rawValue)
                                }
                            }
                        }
                    }
                }
                Menu("Monitor Tap") {
                    ForEach(MonitorTapMode.allCases) { mode in
                        Button {
                            channel.monitorTapMode = mode
                            onChange(false)
                        } label: {
                            if channel.monitorTapMode == mode {
                                Label(mode.label, systemImage: "checkmark")
                            } else {
                                Text(mode.label)
                            }
                        }
                    }
                }
                Button("Routing…") { showRoutingPopover = true }
            } else {
                Button("Edit Apps…") {
                    onSelect()
                    showAppGroupPopover = true
                }
                Button("Rename…") {
                    renameDraft = channel.name
                    showRenamePopover = true
                }
                Button("Routing…") { showRoutingPopover = true }
            }

            Divider()

            Button(channel.mutedMonitor ? "Unmute Headphones" : "Mute Headphones") {
                channel.mutedMonitor.toggle()
                onChange(false)
            }
            Button(channel.mutedStream ? "Unmute Stream" : "Mute Stream") {
                channel.mutedStream.toggle()
                onChange(false)
            }
            Button(channel.mutedMicFX ? "Unmute MicFX" : "Mute MicFX") {
                channel.mutedMicFX.toggle()
                onChange(false)
            }
            Button(channel.solo ? "Unsolo" : "Solo") {
                channel.solo.toggle()
                onChange(false)
            }

            Divider()

            Button(channel.linkMonitorStream ? "Unlink Faders" : "Link Faders (Keep Offset)") {
                channel.setLinkMonitorStream(!channel.linkMonitorStream)
                onChange(false)
            }
            Button("Reset Faders to 0 dB") {
                if let reset = onResetFaders {
                    reset()
                } else {
                    channel.setVolumeIndependent(1.0, for: .monitor)
                    channel.setVolumeIndependent(1.0, for: .stream)
                    channel.linkOffsetDb = 0.0
                    onChange(false)
                }
            }
            Button(channel.dsp.bypassAll ? "Enable DSP" : "Bypass DSP") {
                channel.dsp.bypassAll.toggle()
                onChange(false)
            }

            if let onDelete = onDelete {
                Divider()
                Button("Remove Channel…", role: .destructive) {
                    onDelete()
                }
            }
        }
    }

    private var micFXRoutingPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "waveform.badge.mic")
                    .foregroundColor(Theme.text1)
                Text("PowerWave MicFX Send")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.text0)
                Spacer()
                Button {
                    channel.mutedMicFX.toggle()
                    onChange(false)
                } label: {
                    Image(systemName: channel.mutedMicFX ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11))
                        .foregroundColor(channel.mutedMicFX ? Theme.danger : Theme.text1)
                }
                .buttonStyle(.plain)
                .help(channel.mutedMicFX ? "Unmute send to PowerWave MicFX" : "Mute send to PowerWave MicFX")
            }

            StudioSliderRow(
                label: "Send Level",
                value: Binding(
                    get: { channel.micFXVolume },
                    set: {
                        channel.setVolume($0, for: .micFX)
                        onChange(true)
                    }
                ),
                range: 0...1.5,
                unit: "",
                decimals: 2,
                accent: channel.mutedMicFX ? Theme.text2 : Theme.text1,
                onCommit: { onChange(false) }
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

public struct AppGroupEditorPopover: View {
    @State private var name: String
    @State private var selectedIDs: Set<String>
    @State private var allApps: [RunningAudioApp] = []
    let initialApps: [TappedApp]
    let onSave: ([TappedApp], String) -> Void

    public init(channelName: String, initialApps: [TappedApp], onSave: @escaping ([TappedApp], String) -> Void) {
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

    public var body: some View {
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

/// Dashed ghost lane pinned at the rightmost edge of the mixer deck for adding mics or app groups.
public struct AddChannelGhostStrip: View {
    let action: () -> Void
    @State private var isHovering: Bool = false

    public init(action: @escaping () -> Void) {
        self.action = action
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: action) {
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(isHovering ? Theme.cyan.opacity(0.18) : Theme.controlSurface.opacity(0.7))
                        .frame(width: 34, height: 34)
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(isHovering ? Theme.cyan : Theme.text1)
                }
                VStack(spacing: 2) {
                    Text("Add\nChannel")
                        .font(.system(size: 12, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .foregroundColor(isHovering ? Theme.text0 : Theme.text1)
                    Text("Mic · Apps")
                        .font(Theme.mono10)
                        .foregroundColor(Theme.text2)
                }
            }
            .frame(width: 84)
            .frame(maxHeight: .infinity)
            .background(
                shape.fill(isHovering ? Theme.raisedSurface.opacity(0.65) : Theme.deckBg.opacity(0.35))
            )
            .overlay(
                shape.strokeBorder(
                    isHovering ? Theme.cyan.opacity(0.65) : Theme.hairline.opacity(1.6),
                    style: StrokeStyle(lineWidth: 1.25, dash: [6, 5])
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Add a microphone or multi-app audio group channel (e.g. Spotify + Apple Music)")
    }
}

/// GarageBand-style perceptual vertical fader with zero-jitter local drag tracking (unity 0 dB at 80% travel)
public struct VerticalStudioFader: View {
    @Binding var value: Float // 0.0 ... 1.5 (unity = 1.0)
    let accent: Color
    let onEditingChanged: ((Bool) -> Void)?

    @State private var dragStartNorm: Double? = nil
    @State private var localDragGain: Float? = nil

    public init(value: Binding<Float>, accent: Color, onEditingChanged: ((Bool) -> Void)? = nil) {
        self._value = value
        self.accent = accent
        self.onEditingChanged = onEditingChanged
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
        let activeGain = localDragGain ?? value
        GeometryReader { geo in
            let h = geo.size.height
            let w = geo.size.width
            let thumbH: CGFloat = 18
            let usableH = max(1, h - thumbH)
            let norm = Self.gainToNorm(activeGain)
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
                    .fill(accent.opacity(0.80))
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
            .animation(localDragGain == nil ? .interactiveSpring(response: 0.16, dampingFraction: 0.86) : nil, value: value)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let isFine = NSEvent.modifierFlags.contains(.shift)
                        if dragStartNorm == nil {
                            dragStartNorm = Self.gainToNorm(value)
                            onEditingChanged?(true)
                        }
                        let nextGain: Float
                        if isFine, let start = dragStartNorm {
                            let next = start + Double(-g.translation.height) / Double(usableH * 5.0)
                            nextGain = Self.normToGain(next)
                        } else {
                            let rawNorm = 1.0 - Double(g.location.y - thumbH * 0.5) / Double(usableH)
                            nextGain = Self.normToGain(rawNorm)
                        }
                        localDragGain = nextGain
                        value = nextGain
                    }
                    .onEnded { _ in
                        dragStartNorm = nil
                        localDragGain = nil
                        onEditingChanged?(false)
                    }
            )
            .onTapGesture(count: 2) {
                value = 1.0
                onEditingChanged?(false)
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
    let onChange: (Bool) -> Void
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
        onChange: @escaping (Bool) -> Void,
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
                    .fill(active ? Theme.signal : Theme.text2.opacity(0.4))
                    .frame(width: 6, height: 6)
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(muted ? Theme.danger : accent)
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
                    .help("Choose which headphones or speakers receive the Monitor mix")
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

                Button(action: { muted.toggle(); onChange(false) }) {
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
                .focusEffectDisabled()
                .help(muted ? "Unmute \(title) master bus" : "Mute \(title) master bus")
            }

            HStack(spacing: 10) {
                Slider(
                    value: Binding(get: { Double(volume) }, set: { volume = Float($0); onChange(true) }),
                    in: 0...1.5,
                    onEditingChanged: { editing in
                        if !editing { onChange(false) }
                    }
                )
                .tint(muted ? Theme.text2 : accent)
                .controlSize(.small)
                .help("Master \(title) bus volume")

                BusLiveLED(meters: meters, bus: bus)
                    .frame(width: 108, height: 10)
                    .help("Live \(title) bus stereo peak meter")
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
