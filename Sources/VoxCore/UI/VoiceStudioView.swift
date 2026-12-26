import SwiftUI

// Leaf meter observers — isolate 24fps telemetry updates so knobs, sliders & menus never re-render
private struct LiveLevelHeader: View {
    @ObservedObject var meters: MeterBus
    let channelID: String

    var body: some View {
        let m = meters.channelMeters[channelID] ?? MeterData()
        HStack(spacing: 10) {
            Text(m.inputPeakL <= -90 ? "IN --" : String(format: "IN %.1f", m.inputPeakL))
                .font(Theme.mono10).foregroundColor(Theme.text1)
                .frame(width: 58, alignment: .trailing)
            Text(m.outputPeakL <= -90 ? "OUT --" : String(format: "OUT %.1f", m.outputPeakL))
                .font(Theme.mono10).foregroundColor(m.clipped ? Theme.danger : Theme.text1)
                .frame(width: 66, alignment: .trailing)
            Text(m.lufs <= -69 ? "-- LUFS" : String(format: "%.1f LUFS", m.lufs))
                .font(Theme.mono10).foregroundColor(Theme.text1)
                .frame(width: 68, alignment: .trailing)
        }
        .monospacedDigit()
    }
}

private struct StageGRBadge: View {
    @ObservedObject var meters: MeterBus
    let channelID: String
    let stage: ChainStage

    var body: some View {
        let m = meters.channelMeters[channelID] ?? MeterData()
        let (gr, maxDb): (Float, Float) = {
            switch stage {
            case .gate: return (m.gateGR, 36)
            case .deEsser: return (m.deesserGR, 12)
            case .compressor: return (m.compGR, 18)
            case .limiter: return (m.limiterGR, 12)
            default: return (0, 12)
            }
        }()
        GainReductionBar(label: "", grDb: gr, maxDb: maxDb, color: Theme.silver)
            .frame(width: 112)
    }
}

private enum ChainStage: String, CaseIterable, Identifiable {
    case isolation = "Voice Isolation"
    case inputHPF = "Input & HPF"
    case gate = "Noise Gate"
    case eq = "4-Band EQ"
    case deEsser = "De-Esser"
    case compressor = "Compressor"
    case limiter = "ClipGuard Limiter"
    case plugins = "AU / VST3 Plugins"

    var id: String { rawValue }

    var actionKey: String {
        switch self {
        case .isolation: return "isolation"
        case .inputHPF: return "inputhpf"
        case .gate: return "gate"
        case .eq: return "eq"
        case .deEsser: return "deesser"
        case .compressor: return "compressor"
        case .limiter: return "limiter"
        case .plugins: return "plugins"
        }
    }

    static func from(actionKey: String) -> ChainStage? {
        let key = actionKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "isolation", "voiceisolation", "voice_isolation": return .isolation
        case "input", "hpf", "inputhpf", "input_hpf": return .inputHPF
        case "gate", "noisegate", "noise_gate": return .gate
        case "eq", "4bandeq", "4-band eq": return .eq
        case "deesser", "de-esser", "de_esser": return .deEsser
        case "compressor", "comp": return .compressor
        case "limiter", "clipguard": return .limiter
        case "plugins", "plugin", "fx": return .plugins
        default:
            return ChainStage.allCases.first { $0.rawValue.lowercased() == key }
        }
    }

    var glyphKind: DSPGlyphKind {
        switch self {
        case .isolation: return .isolation
        case .inputHPF: return .inputHPF
        case .gate: return .gate
        case .eq: return .eq
        case .deEsser: return .deEsser
        case .compressor: return .compressor
        case .limiter: return .limiter
        case .plugins: return .plugins
        }
    }

    var helperTooltip: String {
        switch self {
        case .isolation: return "Apple Neural Engine strips room reverb, fans, and keyboard noise (76 ms latency)"
        case .inputHPF: return "Sets preamp trim and removes sub-bass boom/desk rumble below the cutoff"
        case .gate: return "Smoothly attenuates background room noise when you stop speaking"
        case .eq: return "4-band parametric equalizer for chest warmth, mud cut, clarity, and air"
        case .deEsser: return "Dynamically softens harsh 'S' and 'SH' sibilance without dulling your voice"
        case .compressor: return "Evens out quiet and loud syllables for a consistent broadcast voice"
        case .limiter: return "Lookahead brickwall ceiling prevents digital clipping on sudden peaks"
        case .plugins: return "Third-party Audio Unit (.component) and VST3 (.vst3) insert slots"
        }
    }
}

/// Unified GarageBand-inspired Studio workspace:
/// Spectrum & 4-Band EQ + 5 Smart Knobs + Voice Isolation on top,
/// collapsible 8-stage Pro-Audio Signal Chain directly underneath.
public struct VoiceStudioView: View {
    @ObservedObject var state: AppState
    @Binding var channel: ChannelModel
    let onOpenPluginBrowser: () -> Void

    @State private var expandedStage: ChainStage? = nil
    @State private var showSavePresetPopover: Bool = false
    @State private var showInterfacePopover: Bool = false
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

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    channelHeaderBar
                        .id("studio-top")

                    if let err = state.channelErrors[channel.id] {
                        errorBanner(err)
                    }

                    if channel.kind.isHardware {
                        micHardwareCard
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            HStack(spacing: 6) {
                                ProAudioGlyph(kind: .eq, color: Theme.text1, size: 13)
                                Text("Spectrum & EQ")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Theme.text1)
                            }
                            .help("Real-time 2048-pt FFT speaking analyzer with interactive 4-band parametric EQ")
                            Spacer()
                            LiveLevelHeader(meters: state.meters, channelID: channel.id)
                        }
                        SpectrumEQView(
                            dsp: $channel.dsp,
                            meters: state.meters,
                            channelID: channel.id,
                            sampleRate: state.sampleRate,
                            height: channel.kind.isHardware ? 186 : 216,
                            onCommit: { state.channelDidMutate(channel, liveDrag: true) }
                        )
                    }

                    smartControlsPanel

                    if channel.kind.isHardware {
                        voiceIsolationRow
                    }

                    Divider()
                        .overlay(Theme.hairline)
                        .padding(.top, 4)

                    HStack {
                        Text("Signal Chain")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.text1)
                        Text("8 Stages · Pre-Fader Order")
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text2)
                        Spacer()
                        if expandedStage != nil {
                            Button("Collapse") {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    expandedStage = nil
                                    state.expandedChainStageID = nil
                                }
                            }
                            .buttonStyle(.plain)
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text2)
                            .help("Collapse expanded DSP stage details")
                        }
                    }
                    .padding(.top, 2)
                    .id("studio-chain")

                    VStack(spacing: 7) {
                        ForEach(ChainStage.allCases) { stage in
                            chainStageCard(stage)
                                .id("stage-\(stage.actionKey)")
                        }
                    }
                }
                .padding(18)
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
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.windowBg)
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
        } else if let stage = ChainStage.from(actionKey: key) {
            anchorID = "stage-\(stage.actionKey)"
            anchor = .center
        } else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            proxy.scrollTo(anchorID, anchor: anchor)
        }
    }

    private var micHardwareCard: some View {
        let activeProfile = MicrophoneLibrary.profile(id: channel.micProfileID)
        let activeIface = state.activeInterfaceProfile(for: channel)
        let detection = state.detectedHardware(for: channel)
        let autoMatchProfile: MicrophoneProfile? = {
            if case .exactMic(let p, _) = detection, p.id != channel.micProfileID {
                return p
            }
            return nil
        }()
        let signalLine: String = {
            if let iface = activeIface, let mic = activeProfile {
                return "\(mic.model) → \(iface.displayName)"
            }
            if let iface = activeIface {
                return "→ \(iface.displayName)"
            }
            if let det = detection {
                return det.summaryLabel
            }
            return "Select a microphone profile"
        }()

        return ZStack {
            StudioHardwareBackdrop(cornerRadius: 14)
            HStack(spacing: 14) {
                Button {
                    state.showMicPicker = true
                } label: {
                    FloatingHardwareCutoutView(mic: activeProfile, size: 92, shadowTier: .hero)
                        .frame(width: 96, height: 96)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Change microphone profile from the 20-mic studio library")

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(activeProfile?.displayName ?? "Select Microphone")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Theme.text0)
                            .lineLimit(1)
                        if let cat = activeProfile?.category {
                            VoxMetadataPill(cat.rawValue, fontSize: 9)
                        }
                        if let conn = activeProfile?.connection {
                            VoxMetadataPill(conn.rawValue, fontSize: 9)
                        }
                    }

                    Text(signalLine)
                        .font(Theme.mono10)
                        .foregroundColor(Theme.text1)
                        .lineLimit(1)

                    HStack(spacing: 7) {
                        Button {
                            state.showMicPicker = true
                        } label: {
                            VoxSecondaryButtonLabel("Change Mic", compact: true)
                        }
                        .buttonStyle(.plain)
                        .help("Choose from 20 tuned studio microphone profiles")

                        Button {
                            state.openOnboarding(step: 1)
                        } label: {
                            VoxSecondaryButtonLabel("Setup Rig…", compact: true)
                        }
                        .buttonStyle(.plain)
                        .help("Launch the 3-step hardware detection & mic check wizard")

                        if let match = autoMatchProfile {
                            Button {
                                state.selectMicrophoneProfile(match, forChannelID: channel.id, applyPreset: true)
                            } label: {
                                VoxPrimaryButtonLabel("Apply \(match.model)")
                            }
                            .buttonStyle(.plain)
                            .help("Auto-detected \(match.displayName) — click to load its matched studio EQ & dynamics")
                        }
                    }
                    .padding(.top, 2)
                }

                Spacer(minLength: 4)

                if let iface = activeIface {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Theme.text1)

                        Button {
                            showInterfacePopover = true
                        } label: {
                            VStack(spacing: 2) {
                                FloatingHardwareCutoutView(audioInterface: iface, width: 114, height: 68, shadowTier: .hero)
                                Text(iface.shortName)
                                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                    .foregroundColor(Theme.text2)
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Change audio interface (\(iface.displayName) · \(iface.maxGainDb) dB max gain)")
                        .popover(isPresented: $showInterfacePopover, arrowEdge: .bottom) {
                            InterfacePickerPopover(state: state, channelID: channel.id, isPresented: $showInterfacePopover)
                        }
                    }
                } else {
                    Button {
                        showInterfacePopover = true
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "slider.horizontal.below.rectangle")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundColor(Theme.text2)
                            Text("Interface")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundColor(Theme.text2)
                        }
                        .frame(width: 72, height: 68)
                        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, style: StrokeStyle(lineWidth: 0.75, dash: [4, 3])))
                    }
                    .buttonStyle(.plain)
                    .help("Assign your audio interface from the 20-interface studio library")
                    .popover(isPresented: $showInterfacePopover, arrowEdge: .bottom) {
                        InterfacePickerPopover(state: state, channelID: channel.id, isPresented: $showInterfacePopover)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(height: 112)
    }

    private var channelHeaderBar: some View {
        HStack(spacing: 10) {
            if channel.kind.isHardware {
                MicThumbnailView(profile: MicrophoneLibrary.profile(id: channel.micProfileID), size: 24, cornerRadius: 6)
            } else {
                AppIconStackView(
                    apps: channel.kind.tappedApps,
                    size: 22,
                    fallbackSymbol: channel.sfSymbol,
                    accent: Theme.text1
                )
            }
            Text(channel.name)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(Theme.text0)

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
                .frame(maxWidth: 160)
                .controlSize(.small)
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
                .frame(maxWidth: 96)
                .controlSize(.small)
                .help("Choose which input jack(s) to capture (e.g. Ch 1 Mono → Center for Scarlett SM7B)")
            }

            Spacer()

            Menu {
                ForEach(state.allPresets()) { p in
                    Button {
                        state.applyPreset(p, toChannelID: channel.id)
                    } label: {
                        if state.activePresetName == p.name {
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
                HStack(spacing: 5) {
                    Text(state.activePresetName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Theme.text0)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(Theme.text2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.controlSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Switch or save a complete voice preset (updates EQ, dynamics & Voice Isolation)")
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
                        .tint(Theme.cyan)
                        .controlSize(.small)
                    }
                }
                .padding(12)
                .background(Theme.raisedSurface)
            }

            let isAppPassThrough = !channel.kind.isHardware && channel.dsp.bypassAll
            Button {
                channel.dsp.bypassAll.toggle()
                state.channelDidMutate(channel)
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(isAppPassThrough || channel.dsp.bypassAll ? Theme.text2 : Theme.accent)
                        .frame(width: 6, height: 6)
                    Text(isAppPassThrough ? "Pass-Through" : (channel.dsp.bypassAll ? "DSP Bypassed" : "DSP On"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(isAppPassThrough || channel.dsp.bypassAll ? Theme.text1 : Theme.text0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.controlSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(isAppPassThrough
                ? "Clean pass-through (no EQ/dynamics on this app channel) — click to enable DSP processing"
                : "Toggle all built-in DSP processing (HPF, Gate, EQ, De-Esser, Comp, Limiter) on or off")
        }
        .frame(height: 40)
    }

    private var smartControlsPanel: some View {
        let eq0 = channel.dsp.eqBands.indices.contains(0)
        let eq2 = channel.dsp.eqBands.indices.contains(2)
        let eq3 = channel.dsp.eqBands.indices.contains(3)

        return HStack(spacing: 0) {
            VStack(spacing: 2) {
                ProAudioGlyph(kind: .inputHPF, color: Theme.text1, size: 11)
                StudioKnob(
                    label: "Gain",
                    value: Binding(
                        get: { channel.dsp.inputGainDb },
                        set: { channel.dsp.inputGainDb = $0; state.channelDidMutate(channel) }
                    ),
                    range: -12...24,
                    defaultValue: 0,
                    unit: " dB",
                    decimals: 1,
                    accent: Theme.accent,
                    size: 54,
                    bipolar: true,
                    bypassed: channel.dsp.bypassAll,
                    onCommit: { state.channelDidMutate(channel) }
                )
            }
            .frame(maxWidth: .infinity)
            .help("Input preamp trim before EQ and compression (double-click to reset to 0 dB)")

            VStack(spacing: 2) {
                ProAudioGlyph(kind: .eq, color: Theme.text1, size: 11)
                StudioKnob(
                    label: "Warmth",
                    value: Binding(
                        get: { eq0 ? channel.dsp.eqBands[0].gainDb : 0 },
                        set: {
                            guard channel.dsp.eqBands.indices.contains(0) else { return }
                            channel.dsp.eqEnabled = true
                            channel.dsp.eqBands[0].enabled = true
                            channel.dsp.eqBands[0].gainDb = $0
                            state.channelDidMutate(channel)
                        }
                    ),
                    range: -12...12,
                    defaultValue: 0,
                    unit: " dB",
                    decimals: 1,
                    accent: Theme.accent,
                    size: 54,
                    bipolar: true,
                    bypassed: channel.dsp.bypassAll || !channel.dsp.eqEnabled,
                    onCommit: { state.channelDidMutate(channel) }
                )
            }
            .frame(maxWidth: .infinity)
            .help("Low-shelf body around 110 Hz — add chest warmth or reduce boominess")

            VStack(spacing: 2) {
                ProAudioGlyph(kind: .eq, color: Theme.text1, size: 11)
                StudioKnob(
                    label: "Presence",
                    value: Binding(
                        get: { eq2 ? channel.dsp.eqBands[2].gainDb : 0 },
                        set: {
                            guard channel.dsp.eqBands.indices.contains(2) else { return }
                            channel.dsp.eqEnabled = true
                            channel.dsp.eqBands[2].enabled = true
                            channel.dsp.eqBands[2].gainDb = $0
                            state.channelDidMutate(channel)
                        }
                    ),
                    range: -12...12,
                    defaultValue: 0,
                    unit: " dB",
                    decimals: 1,
                    accent: Theme.accent,
                    size: 54,
                    bipolar: true,
                    bypassed: channel.dsp.bypassAll || !channel.dsp.eqEnabled,
                    onCommit: { state.channelDidMutate(channel) }
                )
            }
            .frame(maxWidth: .infinity)
            .help("Mid-high clarity around 3.6 kHz — helps speech cut cleanly through a mix")

            VStack(spacing: 2) {
                ProAudioGlyph(kind: .deEsser, color: Theme.text1, size: 11)
                StudioKnob(
                    label: "Air",
                    value: Binding(
                        get: { eq3 ? channel.dsp.eqBands[3].gainDb : 0 },
                        set: {
                            guard channel.dsp.eqBands.indices.contains(3) else { return }
                            channel.dsp.eqEnabled = true
                            channel.dsp.eqBands[3].enabled = true
                            channel.dsp.eqBands[3].gainDb = $0
                            state.channelDidMutate(channel)
                        }
                    ),
                    range: -12...12,
                    defaultValue: 0,
                    unit: " dB",
                    decimals: 1,
                    accent: Theme.accent,
                    size: 54,
                    bipolar: true,
                    bypassed: channel.dsp.bypassAll || !channel.dsp.eqEnabled,
                    onCommit: { state.channelDidMutate(channel) }
                )
            }
            .frame(maxWidth: .infinity)
            .help("High-shelf sparkle above 9.5 kHz for crisp broadcast sheen")

            VStack(spacing: 2) {
                ProAudioGlyph(kind: .compressor, color: Theme.text1, size: 11)
                StudioKnob(
                    label: "Comp",
                    value: Binding(
                        get: { channel.dsp.compThresholdDb },
                        set: {
                            channel.dsp.compEnabled = true
                            channel.dsp.compThresholdDb = $0
                            state.channelDidMutate(channel)
                        }
                    ),
                    range: -36...(-4),
                    defaultValue: -18,
                    unit: " dB",
                    decimals: 0,
                    accent: Theme.accent,
                    size: 54,
                    bipolar: false,
                    invertedDisplay: true,
                    bypassed: channel.dsp.bypassAll || !channel.dsp.compEnabled,
                    onCommit: { state.channelDidMutate(channel) }
                )
            }
            .frame(maxWidth: .infinity)
            .help("Compressor threshold — turn clockwise to level out loud & quiet speech more tightly")
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 12)
        .frame(height: 126)
        .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
    }

    private var voiceIsolationRow: some View {
        let breakdown = state.engine.latencyBreakdown(forChannel: channel.id, channelModel: channel, bufferFramesOverride: state.bufferFrames)
        let skippedANE = breakdown.isVoiceIsolationSkippedOnMonitor
        let isoMs = Int((breakdown.voiceIsolationLatencyMs ?? 76.0).rounded())

        return HStack(spacing: 12) {
            ProAudioGlyph(
                kind: .isolation,
                color: channel.voiceIsolationEnabled ? Theme.text1 : Theme.text2,
                size: 16
            )
            Text("Voice Isolation")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Theme.text0)

            Toggle("", isOn: Binding(
                get: { channel.voiceIsolationEnabled },
                set: {
                    channel.voiceIsolationEnabled = $0
                    state.channelDidMutate(channel)
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(Theme.accent)
            .controlSize(.small)
            .help("Enable Apple Neural Engine background noise & reverb removal (adds 76 ms on Stream/MicFX; skipped automatically on DSP Only Monitor)")

            if channel.voiceIsolationEnabled {
                Slider(
                    value: Binding(
                        get: { Double(channel.voiceIsolationStrength) },
                        set: {
                            channel.voiceIsolationStrength = Float($0)
                            state.channelDidMutate(channel, liveDrag: true)
                        }
                    ),
                    in: 0.1...1.0,
                    onEditingChanged: { editing in
                        if !editing { state.channelDidMutate(channel, liveDrag: false) }
                    }
                )
                .tint(Theme.accent)
                .frame(maxWidth: 160)
                .controlSize(.small)
                .help("Voice Isolation wet/dry intensity")

                Text("\(Int((channel.voiceIsolationStrength * 100).rounded()))%")
                    .font(Theme.mono11)
                    .foregroundColor(Theme.text1)
                    .monospacedDigit()
                    .frame(width: 38, alignment: .trailing)
            }

            Spacer()

            if channel.voiceIsolationEnabled {
                Text(skippedANE ? "\(isoMs) ms · Skipped on Monitor" : "\(isoMs) ms · Active on Monitor")
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text1)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
    }

    // MARK: - Chain Stage Card & Detail

    private func chainStageCard(_ stage: ChainStage) -> some View {
        let isExpanded = expandedStage == stage
        let enabled = stageEnabled(stage)
        let accent = stageAccent(stage)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let toggleBinding = stageToggleBinding(stage) {
                    Button {
                        toggleBinding.wrappedValue.toggle()
                        state.channelDidMutate(channel)
                    } label: {
                        StageGlyphBadge(kind: stage.glyphKind, accent: accent, enabled: enabled, size: 26)
                    }
                    .buttonStyle(.plain)
                    .help(enabled ? "Click to bypass \(stage.rawValue)" : "Click to enable \(stage.rawValue)")
                } else {
                    StageGlyphBadge(kind: stage.glyphKind, accent: accent, enabled: enabled, size: 26)
                }

                Text(stage.rawValue)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(enabled ? Theme.text0 : Theme.text2)

                Text(stageSummary(stage))
                    .font(Theme.mono11)
                    .foregroundColor(Theme.text2)
                    .monospacedDigit()

                Spacer()

                if stage == .gate || stage == .deEsser || stage == .compressor || stage == .limiter {
                    StageGRBadge(meters: state.meters, channelID: channel.id, stage: stage)
                }

                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Theme.text2)
                    .frame(width: 16)
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .contentShape(Rectangle())
            .help(stage.helperTooltip)
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.16)) {
                    let next: ChainStage? = isExpanded ? nil : stage
                    expandedStage = next
                    state.expandedChainStageID = next?.actionKey
                }
            }

            if isExpanded {
                Divider().overlay(Theme.hairline)
                stageDetail(stage)
                    .padding(14)
            }
        }
        .background(Theme.raisedSurface, in: shape)
        .overlay(shape.strokeBorder(isExpanded ? Theme.accent.opacity(0.35) : Theme.hairline, lineWidth: 0.75))
    }

    @ViewBuilder
    private func stageDetail(_ stage: ChainStage) -> some View {
        switch stage {
        case .isolation:
            HStack(spacing: 12) {
                StudioSliderRow(
                    label: "Strength",
                    value: Binding(
                        get: { channel.voiceIsolationStrength * 100 },
                        set: { channel.voiceIsolationStrength = $0 / 100; state.channelDidMutate(channel) }
                    ),
                    range: 10...100,
                    unit: "%",
                    decimals: 0,
                    accent: Theme.accent
                )
            }
        case .inputHPF:
            VStack(spacing: 10) {
                HStack(spacing: 16) {
                    StudioSliderRow(
                        label: "Preamp Trim",
                        value: Binding(
                            get: { channel.dsp.inputGainDb },
                            set: { channel.dsp.inputGainDb = $0; state.channelDidMutate(channel) }
                        ),
                        range: -12...24,
                        unit: " dB",
                        accent: Theme.accent
                    )
                    StudioSliderRow(
                        label: "HPF Cutoff (24 dB/oct)",
                        value: Binding(
                            get: { channel.dsp.hpfFreqHz },
                            set: { channel.dsp.hpfFreqHz = $0; state.channelDidMutate(channel) }
                        ),
                        range: 30...180,
                        unit: " Hz",
                        decimals: 0,
                        accent: Theme.accent
                    )
                }
                HStack {
                    Toggle("Phase Invert (Ø)", isOn: Binding(
                        get: { channel.dsp.phaseInvert },
                        set: { channel.dsp.phaseInvert = $0; state.channelDidMutate(channel) }
                    ))
                    .font(.system(size: 11))
                    Spacer()
                }
            }
        case .gate:
            HStack(spacing: 16) {
                StudioSliderRow(
                    label: "Threshold",
                    value: Binding(
                        get: { channel.dsp.gateThresholdDb },
                        set: { channel.dsp.gateThresholdDb = $0; state.channelDidMutate(channel) }
                    ),
                    range: -70...(-15),
                    unit: " dB",
                    decimals: 0,
                    accent: Theme.accent
                )
                StudioSliderRow(
                    label: "Floor",
                    value: Binding(
                        get: { channel.dsp.gateRangeDb },
                        set: { channel.dsp.gateRangeDb = $0; state.channelDidMutate(channel) }
                    ),
                    range: -60...0,
                    unit: " dB",
                    decimals: 0,
                    accent: Theme.accent
                )
                StudioSliderRow(
                    label: "Release",
                    value: Binding(
                        get: { channel.dsp.gateReleaseMs },
                        set: { channel.dsp.gateReleaseMs = $0; state.channelDidMutate(channel) }
                    ),
                    range: 20...600,
                    unit: " ms",
                    decimals: 0,
                    accent: Theme.accent
                )
            }
        case .eq:
            SpectrumEQView(
                dsp: $channel.dsp,
                meters: state.meters,
                channelID: channel.id,
                sampleRate: state.sampleRate,
                height: 170,
                onCommit: { state.channelDidMutate(channel) }
            )
        case .deEsser:
            HStack(spacing: 16) {
                StudioSliderRow(
                    label: "Frequency",
                    value: Binding(
                        get: { channel.dsp.deesserFreqHz },
                        set: { channel.dsp.deesserFreqHz = $0; state.channelDidMutate(channel) }
                    ),
                    range: 4500...9500,
                    unit: " Hz",
                    decimals: 0,
                    accent: Theme.accent
                )
                StudioSliderRow(
                    label: "Threshold",
                    value: Binding(
                        get: { channel.dsp.deesserThresholdDb },
                        set: { channel.dsp.deesserThresholdDb = $0; state.channelDidMutate(channel) }
                    ),
                    range: -40...(-8),
                    unit: " dB",
                    decimals: 0,
                    accent: Theme.accent
                )
                StudioSliderRow(
                    label: "Max Cut",
                    value: Binding(
                        get: { channel.dsp.deesserMaxCutDb },
                        set: { channel.dsp.deesserMaxCutDb = $0; state.channelDidMutate(channel) }
                    ),
                    range: 0...14,
                    unit: " dB",
                    decimals: 1,
                    accent: Theme.accent
                )
            }
        case .compressor:
            HStack(spacing: 16) {
                StudioSliderRow(
                    label: "Threshold",
                    value: Binding(
                        get: { channel.dsp.compThresholdDb },
                        set: { channel.dsp.compThresholdDb = $0; state.channelDidMutate(channel) }
                    ),
                    range: -36...(-4),
                    unit: " dB",
                    decimals: 0,
                    accent: Theme.accent
                )
                StudioSliderRow(
                    label: "Ratio",
                    value: Binding(
                        get: { channel.dsp.compRatio },
                        set: { channel.dsp.compRatio = $0; state.channelDidMutate(channel) }
                    ),
                    range: 1.2...10.0,
                    unit: ":1",
                    decimals: 1,
                    accent: Theme.accent
                )
                StudioSliderRow(
                    label: "Makeup",
                    value: Binding(
                        get: { channel.dsp.compMakeupDb },
                        set: { channel.dsp.compMakeupDb = $0; state.channelDidMutate(channel) }
                    ),
                    range: 0...16,
                    unit: " dB",
                    decimals: 1,
                    accent: Theme.accent
                )
            }
        case .limiter:
            HStack(spacing: 16) {
                StudioSliderRow(
                    label: "Ceiling",
                    value: Binding(
                        get: { channel.dsp.limiterCeilingDb },
                        set: { channel.dsp.limiterCeilingDb = $0; state.channelDidMutate(channel) }
                    ),
                    range: -6.0...(-0.1),
                    unit: " dBTP",
                    decimals: 1,
                    accent: Theme.accent
                )
                StudioSliderRow(
                    label: "Release",
                    value: Binding(
                        get: { channel.dsp.limiterReleaseMs },
                        set: { channel.dsp.limiterReleaseMs = $0; state.channelDidMutate(channel) }
                    ),
                    range: 20...300,
                    unit: " ms",
                    decimals: 0,
                    accent: Theme.accent
                )
            }
        case .plugins:
            VStack(spacing: 6) {
                ForEach(Array(channel.fxSlots.enumerated()), id: \.element.id) { idx, slot in
                    HStack(spacing: 8) {
                        Button { state.toggleFXSlotBypass(channelID: channel.id, slotID: slot.id) } label: {
                            Circle()
                                .fill(slot.bypassed ? Theme.text2.opacity(0.35) : Theme.accent)
                                .frame(width: 8, height: 8)
                        }
                        .buttonStyle(.plain)
                        .help(slot.bypassed ? "Enable \(slot.plugin.name)" : "Bypass \(slot.plugin.name)")

                        VoxMetadataPill(slot.plugin.format.rawValue, fontSize: 9)

                        Text(slot.plugin.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(slot.bypassed ? Theme.text2 : Theme.text0)

                        Text(slot.plugin.vendor)
                            .font(.system(size: 11))
                            .foregroundColor(Theme.text2)

                        Spacer()

                        Button { state.moveFXSlot(channelID: channel.id, slotID: slot.id, direction: -1) } label: {
                            Image(systemName: "chevron.up").font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                        .disabled(idx == 0)
                        .foregroundColor(idx == 0 ? Theme.text2.opacity(0.3) : Theme.text1)
                        .help("Move plugin earlier in the signal chain")

                        Button { state.moveFXSlot(channelID: channel.id, slotID: slot.id, direction: 1) } label: {
                            Image(systemName: "chevron.down").font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                        .disabled(idx == channel.fxSlots.count - 1)
                        .foregroundColor(idx == channel.fxSlots.count - 1 ? Theme.text2.opacity(0.3) : Theme.text1)
                        .help("Move plugin later in the signal chain")

                        Button("Editor") {
                            state.openPluginUI(channelID: channel.id, slotID: slot.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Open \(slot.plugin.name)'s native plugin editor window")

                        Button { state.removeFXSlot(channelID: channel.id, slotID: slot.id) } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10))
                                .foregroundColor(Theme.coral)
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(slot.plugin.name) from this channel")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.recessedTrack.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                HStack {
                    if channel.fxSlots.isEmpty {
                        Text("No third-party plugins loaded")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.text2)
                    }
                    Spacer()
                    Button(action: onOpenPluginBrowser) {
                        VoxPrimaryButtonLabel("+ Add Plugin")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func stageEnabled(_ stage: ChainStage) -> Bool {
        switch stage {
        case .isolation: return channel.voiceIsolationEnabled
        case .inputHPF: return channel.dsp.hpfEnabled
        case .gate: return channel.dsp.gateEnabled
        case .eq: return channel.dsp.eqEnabled
        case .deEsser: return channel.dsp.deesserEnabled
        case .compressor: return channel.dsp.compEnabled
        case .limiter: return channel.dsp.limiterEnabled
        case .plugins: return !channel.fxSlots.filter { !$0.bypassed }.isEmpty
        }
    }

    private func stageAccent(_ stage: ChainStage) -> Color {
        Theme.accent
    }

    private func stageToggleBinding(_ stage: ChainStage) -> Binding<Bool>? {
        switch stage {
        case .isolation: return $channel.voiceIsolationEnabled
        case .inputHPF: return $channel.dsp.hpfEnabled
        case .gate: return $channel.dsp.gateEnabled
        case .eq: return $channel.dsp.eqEnabled
        case .deEsser: return $channel.dsp.deesserEnabled
        case .compressor: return $channel.dsp.compEnabled
        case .limiter: return $channel.dsp.limiterEnabled
        case .plugins: return nil
        }
    }

    private func stageSummary(_ stage: ChainStage) -> String {
        switch stage {
        case .isolation: return channel.voiceIsolationEnabled ? "\(Int((channel.voiceIsolationStrength * 100).rounded()))%" : "Off"
        case .inputHPF: return String(format: "%+.1f dB · %d Hz", channel.dsp.inputGainDb, Int(channel.dsp.hpfFreqHz))
        case .gate: return "\(Int(channel.dsp.gateThresholdDb)) dB"
        case .eq: return channel.dsp.eqEnabled ? "4 bands" : "Off"
        case .deEsser: return String(format: "%.1f kHz", channel.dsp.deesserFreqHz / 1000)
        case .compressor: return String(format: "%.0f dB · %.1f:1", channel.dsp.compThresholdDb, channel.dsp.compRatio)
        case .limiter: return String(format: "%.1f dBTP", channel.dsp.limiterCeilingDb)
        case .plugins: return "\(channel.fxSlots.filter { !$0.bypassed }.count) active"
        }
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
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.warning.opacity(0.28), lineWidth: 0.75))
    }
}
