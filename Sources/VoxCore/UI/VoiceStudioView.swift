import SwiftUI

// Leaf meter observer so 30fps telemetry updates never re-render header buttons or Pedalboard
private struct LiveLevelHeader: View {
    @ObservedObject var meters: MeterBus
    let channelID: String
    var compact: Bool = false

    var body: some View {
        let m = meters.channelMeters[channelID] ?? MeterData()
        HStack(spacing: compact ? 6 : 10) {
            Text(m.inputPeakL <= -90 ? "IN --" : String(format: "IN %.1f", m.inputPeakL))
                .font(.system(size: compact ? 9.5 : 10, weight: .medium, design: .monospaced))
                .foregroundColor(Theme.text1)
                .fixedSize()
            Text(m.outputPeakL <= -90 ? "OUT --" : String(format: "OUT %.1f", m.outputPeakL))
                .font(.system(size: compact ? 9.5 : 10, weight: .medium, design: .monospaced))
                .foregroundColor(m.clipped ? Theme.danger : Theme.text1)
                .fixedSize()
            Text(m.lufs <= -69 ? "-- LUFS" : String(format: "%.1f LUFS", m.lufs))
                .font(.system(size: compact ? 9.5 : 10, weight: .medium, design: .monospaced))
                .foregroundColor(Theme.text1)
                .fixedSize()
        }
        .monospacedDigit()
    }
}

/// Adaptive Studio workspace built around the machined-graphite Pedalboard.
/// One unified scroll view, zero redundant 5-knob bar, zero standalone Voice Isolation row.
public struct VoiceStudioView: View {
    @ObservedObject var state: AppState
    @Binding var channel: ChannelModel
    let onOpenPluginBrowser: () -> Void

    @State private var expandedStage: ChainStage? = nil
    @State private var showSavePresetPopover: Bool = false
    @State private var showInterfacePopover: Bool = false
    @State private var showCompactRigPopover: Bool = false
    @State private var showAppGroupEditor: Bool = false
    @State private var newPresetName: String = ""

    public init(
        state: AppState,
        channel: Binding<ChannelModel>,
        onOpenPluginBrowser: @escaping () -> Void
    ) {
        self._state = ObservedObject(wrappedValue: state)
        self._channel = channel
        self.onOpenPluginBrowser = onOpenPluginBrowser
    }

    private var breakdown: ChannelLatencyBreakdown {
        state.engine.latencyBreakdown(forChannel: channel.id, channelModel: channel, bufferFramesOverride: state.bufferFrames)
    }

    public var body: some View {
        GeometryReader { geo in
            let r = geo.size.width
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if r < 576 {
                            compactCombinedHeader(workspaceWidth: r)
                                .id("studio-top")
                            if let err = state.channelErrors[channel.id] {
                                errorBanner(err)
                            }
                            spectrumBlock(height: 100, compactHeader: true)
                            pedalboardSection(boardWidth: r - 24)
                                .id("studio-chain")
                        } else if r < 720 {
                            channelHeaderBar(compact: false)
                                .id("studio-top")
                            if let err = state.channelErrors[channel.id] {
                                errorBanner(err)
                            }
                            if channel.kind.isHardware {
                                rigBar(height: 64, micSize: 48)
                            } else {
                                appGroupSummaryCard(height: 64)
                            }
                            spectrumBlock(height: 140, compactHeader: false)
                            pedalboardSection(boardWidth: r - 24)
                                .id("studio-chain")
                        } else if r < 960 {
                            channelHeaderBar(compact: false)
                                .id("studio-top")
                            if let err = state.channelErrors[channel.id] {
                                errorBanner(err)
                            }
                            HStack(alignment: .top, spacing: 12) {
                                if channel.kind.isHardware {
                                    rigCardSide(width: 244, height: 176, micSize: 72, ifaceW: 88, ifaceH: 52)
                                } else {
                                    appGroupSummaryCard(height: 176)
                                        .frame(width: 244)
                                }
                                spectrumBlock(height: 156, compactHeader: false)
                                    .frame(maxWidth: .infinity)
                            }
                            pedalboardSection(boardWidth: r - 24)
                                .id("studio-chain")
                        } else {
                            channelHeaderBar(compact: false)
                                .id("studio-top")
                            if let err = state.channelErrors[channel.id] {
                                errorBanner(err)
                            }
                            let leftW = min(560, max(372, (r - 36) * 0.40))
                            let rightW = max(320, (r - 36) - leftW)
                            HStack(alignment: .top, spacing: 12) {
                                VStack(spacing: 8) {
                                    if channel.kind.isHardware {
                                        rigBar(height: 96, micSize: 72)
                                    } else {
                                        appGroupSummaryCard(height: 96)
                                    }
                                    spectrumBlock(height: 156, compactHeader: false)
                                }
                                .frame(width: leftW)

                                pedalboardSection(boardWidth: rightW)
                                    .frame(maxWidth: .infinity, alignment: .topLeading)
                                    .id("studio-chain")
                            }
                        }
                    }
                    .padding(12)
                }
                .onAppear {
                    applyExternalStudioState(proxy: proxy)
                }
                .onChange(of: state.expandedChainStageID) { _, _ in
                    applyExternalStudioState(proxy: proxy)
                }
                .onChange(of: state.studioScrollRequestID) { _, _ in
                    applyExternalStudioState(proxy: proxy)
                }
                .onChange(of: expandedStage) { _, next in
                    let nextKey = next?.actionKey
                    if state.expandedChainStageID != nextKey {
                        state.expandedChainStageID = nextKey
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.windowBg)
    }

    private func pedalboardSection(boardWidth: CGFloat) -> some View {
        let isoMs = breakdown.voiceIsolationLatencyMs ?? 76.0
        return SignalChainPedalboardView(
            mode: .studio,
            availableWidth: max(300, boardWidth),
            channelID: channel.id,
            meters: state.meters,
            dsp: Binding(
                get: { channel.dsp },
                set: { next in
                    channel.dsp = next
                    state.channelDidMutate(channel, liveDrag: true)
                }
            ),
            voiceIsolationEnabled: Binding(
                get: { channel.voiceIsolationEnabled },
                set: { next in
                    channel.voiceIsolationEnabled = next
                    state.channelDidMutate(channel, liveDrag: false)
                }
            ),
            voiceIsolationStrength: Binding(
                get: { channel.voiceIsolationStrength },
                set: { next in
                    channel.voiceIsolationStrength = next
                    state.channelDidMutate(channel, liveDrag: true)
                }
            ),
            rackBypassed: Binding(
                get: { channel.rackBypassed },
                set: { next in
                    channel.rackBypassed = next
                    state.channelDidMutate(channel, liveDrag: false)
                }
            ),
            fxSlots: channel.fxSlots,
            expandedStage: $expandedStage,
            selectedEQBandIndex: $state.selectedEQBandIndex,
            voiceIsolationLatencyMs: isoMs,
            voiceIsolationSkippedOnMonitor: breakdown.isVoiceIsolationSkippedOnMonitor,
            onCommitDSP: { state.channelDidMutate(channel, liveDrag: true) },
            onToggleVoiceIsolation: nil,
            onOpenPluginBrowser: onOpenPluginBrowser,
            onToggleFXSlotBypass: { slotID in state.toggleFXSlotBypass(channelID: channel.id, slotID: slotID) },
            onMoveFXSlot: { slotID, dir in state.moveFXSlot(channelID: channel.id, slotID: slotID, direction: dir) },
            onOpenPluginUI: { slotID in state.openPluginUI(channelID: channel.id, slotID: slotID) },
            onRemoveFXSlot: { slotID in state.removeFXSlot(channelID: channel.id, slotID: slotID) }
        )
    }

    private func spectrumBlock(height: CGFloat, compactHeader: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                HStack(spacing: 5) {
                    ProAudioGlyph(kind: .eq, color: Theme.text1, size: 12)
                    Text("Spectrum & EQ")
                        .font(.system(size: compactHeader ? 11 : 12, weight: .semibold))
                        .foregroundColor(Theme.text1)
                }
                .help("Real-time 2048-pt FFT speaking analyzer with interactive 4-band parametric EQ")
                Spacer()
                LiveLevelHeader(meters: state.meters, channelID: channel.id, compact: compactHeader)
            }
            .frame(height: 16)

            SpectrumEQView(
                dsp: $channel.dsp,
                meters: state.meters,
                channelID: channel.id,
                sampleRate: state.sampleRate,
                height: height,
                selectedBandIndex: $state.selectedEQBandIndex,
                onCommit: { state.channelDidMutate(channel, liveDrag: true) }
            )
        }
    }

    private func applyExternalStudioState(proxy: ScrollViewProxy) {
        let desiredStage = state.expandedChainStageID.flatMap { ChainStage.from(actionKey: $0) }
        if expandedStage != desiredStage {
            expandedStage = desiredStage
        }
        guard let rawTarget = state.studioScrollTarget?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawTarget.isEmpty else { return }
        let key = rawTarget.lowercased()
        let anchorID: String
        let anchor: UnitPoint
        if key == "top" || key == "studio-top" {
            anchorID = "studio-top"
            anchor = .top
        } else if key == "chain" || key == "studio-chain" {
            anchorID = "studio-chain"
            anchor = .top
        } else if ChainStage.from(actionKey: key) != nil {
            anchorID = "studio-chain"
            anchor = .top
        } else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            proxy.scrollTo(anchorID, anchor: anchor)
        }
    }

    // MARK: - Responsive Headers & Rig Views

    private func compactCombinedHeader(workspaceWidth: CGFloat) -> some View {
        let collapsePreset = workspaceWidth < 500
        return HStack(spacing: 8) {
            if channel.kind.isHardware {
                Button {
                    showCompactRigPopover.toggle()
                } label: {
                    HStack(spacing: 6) {
                        FloatingHardwareCutoutView(mic: MicrophoneLibrary.profile(id: channel.micProfileID), size: 32, shadowTier: .hero)
                            .frame(width: 32, height: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(channel.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Theme.text0)
                                .lineLimit(1)
                            Text(shortHardwareSubtitle)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundColor(Theme.text2)
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Configure microphone, input device, and interface")
                .popover(isPresented: $showCompactRigPopover, arrowEdge: .bottom) {
                    compactRigPopoverContent
                }
            } else {
                AppIconStackView(
                    apps: channel.kind.tappedApps,
                    size: 22,
                    fallbackSymbol: channel.sfSymbol,
                    accent: Theme.text1
                )
                Text(channel.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.text0)
                    .lineLimit(1)
                editAppsButton
            }

            Spacer(minLength: 4)
            presetMenu(iconOnly: collapsePreset)
            masterBypassButton(compact: true)
        }
        .frame(height: 46)
    }

    private func channelHeaderBar(compact: Bool) -> some View {
        HStack(spacing: 10) {
            if channel.kind.isHardware {
                MicThumbnailView(profile: MicrophoneLibrary.profile(id: channel.micProfileID), size: 22, cornerRadius: 6)
            } else {
                AppIconStackView(
                    apps: channel.kind.tappedApps,
                    size: 22,
                    fallbackSymbol: channel.sfSymbol,
                    accent: Theme.text1
                )
            }
            Text(channel.name)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Theme.text0)
                .lineLimit(1)

            if channel.kind.isHardware {
                hardwareInputPickers
            } else {
                editAppsButton
            }

            Spacer(minLength: 4)
            presetMenu(iconOnly: false)
            masterBypassButton(compact: compact)
        }
        .frame(height: 36)
    }

    @ViewBuilder
    private var hardwareInputPickers: some View {
        if case .hardwareInput(let uid, let inputMode) = channel.kind {
            Picker("", selection: Binding(
                get: { uid },
                set: { newUID in
                    channel.kind = .hardwareInput(deviceUID: newUID, inputMode: inputMode)
                    state.channelDidMutate(channel)
                }
            )) {
                ForEach(state.inputDevices) { dev in
                    Text(dev.name).tag(dev.uid)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 150)
            .controlSize(.small)
            .focusEffectDisabled()
            .help("Select the hardware microphone or audio interface for this channel")

            Picker("", selection: Binding(
                get: { inputMode },
                set: { newMode in
                    channel.kind = .hardwareInput(deviceUID: uid, inputMode: newMode)
                    state.channelDidMutate(channel)
                }
            )) {
                ForEach(HardwareInputMode.allCases) { m in
                    Text(m.shortName).tag(m)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 82)
            .controlSize(.small)
            .focusEffectDisabled()
            .help("Choose which input jack(s) to capture")
        }
    }

    private var editAppsButton: some View {
        Button {
            showAppGroupEditor = true
        } label: {
            VoxSecondaryButtonLabel("Edit Apps…", compact: true)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help("Add or remove apps captured in this channel")
        .popover(isPresented: $showAppGroupEditor, arrowEdge: .bottom) {
            AppGroupEditorPopover(
                channelName: channel.name,
                initialApps: channel.kind.tappedApps,
                onSave: { newApps, newName in
                    state.updateAppTapChannel(channelID: channel.id, apps: newApps, name: newName)
                    showAppGroupEditor = false
                }
            )
        }
    }

    private func presetMenu(iconOnly: Bool) -> some View {
        let displayedName = channel.kind.isHardware
            ? (channel.presetName ?? state.activePresetName)
            : (channel.presetName ?? "Presets")

        return Menu {
            ForEach(state.allPresets()) { p in
                Button {
                    state.applyPreset(p, toChannelID: channel.id)
                } label: {
                    if displayedName == p.name {
                        Label(p.name, systemImage: "checkmark")
                    } else {
                        Text(p.name)
                    }
                }
            }
            Divider()
            Button("Save Preset…") {
                newPresetName = ""
                showSavePresetPopover = true
            }
        } label: {
            Group {
                if iconOnly {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.text0)
                } else {
                    (Text(displayedName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(channel.presetName == nil && !channel.kind.isHardware ? Theme.text2 : Theme.text0)
                     + Text(" ")
                     + Text(Image(systemName: "chevron.down"))
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundColor(Theme.text2))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, iconOnly ? 8 : 9)
            .padding(.vertical, 5)
            .background(Theme.controlSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .focusEffectDisabled()
        .help("Switch or save a voice preset for \(channel.name)")
        .popover(isPresented: $showSavePresetPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Save Custom Preset")
                    .font(.system(size: 12, weight: .semibold))
                TextField("Preset name", text: $newPresetName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                HStack {
                    Spacer()
                    Button("Save") {
                        let trimmed = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            _ = try? state.saveCustomPreset(name: trimmed, fromChannelID: channel.id)
                        }
                        showSavePresetPopover = false
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .controlSize(.small)
                }
            }
            .padding(12)
            .background(Theme.raisedSurface)
        }
    }

    private func masterBypassButton(compact: Bool) -> some View {
        let passThrough = channel.isPassThrough
        let labelText = passThrough ? "Pass-Through" : (channel.dsp.bypassAll ? "DSP Bypassed" : "DSP On")
        return Button {
            channel.dsp.bypassAll.toggle()
            state.channelDidMutate(channel)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(passThrough || channel.dsp.bypassAll ? Theme.text2 : Theme.accent)
                    .frame(width: 6, height: 6)
                Text(compact && !passThrough ? (channel.dsp.bypassAll ? "Bypass" : "DSP On") : labelText)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(passThrough || channel.dsp.bypassAll ? Theme.text1 : Theme.text0)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Theme.controlSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(passThrough
            ? "Clean pass-through (DSP, Voice Isolation & plugins all inactive)"
            : "Master DSP bypass for stages 2-7 (Voice Isolation & plugins stay independent)")
    }

    private var shortHardwareSubtitle: String {
        if case .hardwareInput(let uid, let mode) = channel.kind,
           let dev = state.inputDevices.first(where: { $0.uid == uid }) {
            return "\(dev.name) · \(mode.shortName)"
        }
        return "Configure Rig"
    }

    private var compactRigPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hardware Rig")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.text0)
            hardwareInputPickers
            HStack(spacing: 8) {
                Button {
                    showCompactRigPopover = false
                    state.showMicPicker = true
                } label: {
                    VoxSecondaryButtonLabel("Change Mic", compact: true)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                Button {
                    showCompactRigPopover = false
                    state.openOnboarding(step: 1)
                } label: {
                    VoxSecondaryButtonLabel("Setup Rig…", compact: true)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .padding(12)
        .frame(width: 260)
        .background(Theme.raisedSurface)
    }

    private func rigBar(height: CGFloat, micSize: CGFloat) -> some View {
        let activeProfile = MicrophoneLibrary.profile(id: channel.micProfileID)
        let activeIface = state.activeInterfaceProfile(for: channel)
        let compactBar = height < 80

        return ZStack {
            StudioHardwareBackdrop(cornerRadius: 12)
            HStack(spacing: 12) {
                Button {
                    state.showMicPicker = true
                } label: {
                    FloatingHardwareCutoutView(mic: activeProfile, size: micSize, shadowTier: .hero)
                        .frame(width: micSize + 4, height: micSize + 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Change microphone profile")

                VStack(alignment: .leading, spacing: 2) {
                    Text(activeProfile?.displayName ?? "Select Microphone")
                        .font(.system(size: compactBar ? 13 : 14, weight: .semibold))
                        .foregroundColor(Theme.text0)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if let iface = activeIface {
                            Text("→ \(iface.shortName)")
                                .font(Theme.mono10)
                                .foregroundColor(Theme.text1)
                                .lineLimit(1)
                        }
                        if !compactBar {
                            Button {
                                state.showMicPicker = true
                            } label: {
                                VoxSecondaryButtonLabel("Change Mic", compact: true)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }

                Spacer(minLength: 4)

                if let iface = activeIface {
                    Button {
                        showInterfacePopover = true
                    } label: {
                        FloatingHardwareCutoutView(
                            audioInterface: iface,
                            width: compactBar ? 74 : 96,
                            height: compactBar ? 44 : 58,
                            shadowTier: .hero
                        )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help("Change audio interface (\(iface.displayName))")
                    .popover(isPresented: $showInterfacePopover, arrowEdge: .bottom) {
                        InterfacePickerPopover(state: state, channelID: channel.id, isPresented: $showInterfacePopover)
                    }
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: height)
    }

    private func rigCardSide(width: CGFloat, height: CGFloat, micSize: CGFloat, ifaceW: CGFloat, ifaceH: CGFloat) -> some View {
        let activeProfile = MicrophoneLibrary.profile(id: channel.micProfileID)
        let activeIface = state.activeInterfaceProfile(for: channel)

        return ZStack {
            StudioHardwareBackdrop(cornerRadius: 12)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        state.showMicPicker = true
                    } label: {
                        FloatingHardwareCutoutView(mic: activeProfile, size: micSize, shadowTier: .hero)
                            .frame(width: micSize + 4, height: micSize + 4)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help("Change microphone profile")

                    if let iface = activeIface {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(Theme.text2)
                        Button {
                            showInterfacePopover = true
                        } label: {
                            FloatingHardwareCutoutView(audioInterface: iface, width: ifaceW, height: ifaceH, shadowTier: .hero)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .popover(isPresented: $showInterfacePopover, arrowEdge: .bottom) {
                            InterfacePickerPopover(state: state, channelID: channel.id, isPresented: $showInterfacePopover)
                        }
                    }
                }

                Text(activeProfile?.displayName ?? "Select Microphone")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(Theme.text0)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Button {
                        state.showMicPicker = true
                    } label: {
                        VoxSecondaryButtonLabel("Change Mic", compact: true)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()

                    Button {
                        state.openOnboarding(step: 1)
                    } label: {
                        VoxSecondaryButtonLabel("Setup…", compact: true)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
            .padding(10)
        }
        .frame(width: width, height: height)
    }

    private func appGroupSummaryCard(height: CGFloat) -> some View {
        let apps = channel.kind.tappedApps
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                AppIconStackView(apps: apps, size: 28, fallbackSymbol: channel.sfSymbol, accent: Theme.text1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(apps.count == 1 ? apps[0].appName : "\(apps.count) Apps Tapped")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Theme.text0)
                        .lineLimit(1)
                    Text(state.channelErrors[channel.id] == nil ? "Process Tap Active" : "Idle / Waiting")
                        .font(Theme.mono10)
                        .foregroundColor(state.channelErrors[channel.id] == nil ? Theme.signal : Theme.text2)
                }
                Spacer(minLength: 0)
            }
            if height >= 90 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(apps) { app in
                            VoxMetadataPill(app.appName, fontSize: 9)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .frame(height: height, alignment: .leading)
        .background(Theme.raisedSurface, in: shape)
        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.75))
    }

    private func errorBanner(_ err: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundColor(Theme.warning)
            Text(err)
                .font(Theme.mono10)
                .foregroundColor(Theme.text1)
                .lineLimit(2)
            Spacer()
            Button("Reconnect") {
                state.refreshDevicesAndReconnect()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .focusEffectDisabled()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.warning.opacity(0.28), lineWidth: 0.75))
    }
}
