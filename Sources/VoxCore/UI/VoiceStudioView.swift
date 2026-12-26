import SwiftUI

// Leaf meter observers — isolate 24fps telemetry updates so Sliders/Menus/Forms NEVER re-render!
private struct LiveLevelHeader: View {
    @ObservedObject var meters: MeterBus
    let channelID: String

    var body: some View {
        let m = meters.channelMeters[channelID] ?? MeterData()
        HStack(spacing: 8) {
            Text(m.inputPeakL <= -90 ? "IN --" : String(format: "IN %.1f dB", m.inputPeakL))
                .font(Theme.mono10).foregroundColor(Theme.text1)
                .frame(width: 78, alignment: .trailing)
            Text(m.outputPeakL <= -90 ? "OUT --" : String(format: "OUT %.1f dB", m.outputPeakL))
                .font(Theme.mono10).foregroundColor(m.clipped ? Theme.coral : Theme.emerald)
                .frame(width: 84, alignment: .trailing)
            Text(m.lufs <= -69 ? "-- LUFS" : String(format: "%.1f LUFS", m.lufs))
                .font(Theme.mono10).foregroundColor(Theme.cyan)
                .frame(width: 72, alignment: .trailing)
        }
        .monospacedDigit()
    }
}

private struct LiveGateGRView: View {
    @ObservedObject var meters: MeterBus
    let channelID: String

    var body: some View {
        let gr = (meters.channelMeters[channelID] ?? MeterData()).gateGR
        GainReductionBar(label: "GATE GR", grDb: gr, maxDb: 36, color: Theme.emerald)
    }
}

private struct LiveDeEsserGRView: View {
    @ObservedObject var meters: MeterBus
    let channelID: String

    var body: some View {
        let gr = (meters.channelMeters[channelID] ?? MeterData()).deesserGR
        GainReductionBar(label: "DE-ESS GR", grDb: gr, maxDb: 12, color: Theme.violet)
    }
}

private struct LiveCompLimGRView: View {
    @ObservedObject var meters: MeterBus
    let channelID: String

    var body: some View {
        let m = meters.channelMeters[channelID] ?? MeterData()
        HStack(spacing: 8) {
            GainReductionBar(label: "COMP GR", grDb: m.compGR, maxDb: 18, color: Theme.amber)
            GainReductionBar(label: "CLIPGUARD", grDb: m.limiterGR, maxDb: 12, color: Theme.coral)
        }
    }
}

/// Right-side broadcast voice & DSP workstation for the selected channel
public struct VoiceStudioView: View {
    @ObservedObject var state: AppState
    @Binding var channel: ChannelModel
    let onOpenPluginBrowser: () -> Void

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                topBar

                if let err = state.channelErrors[channel.id] {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.amber)
                        Text(err)
                            .font(Theme.mono10)
                            .foregroundColor(Theme.amber)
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
                    .background(Theme.amber.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.amber.opacity(0.5), lineWidth: 1))
                    .cornerRadius(6)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("SPECTRUM & 4-BAND EQ")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(Theme.text2)
                        Spacer()
                        LiveLevelHeader(meters: state.meters, channelID: channel.id)
                    }
                    SpectrumEQView(
                        dsp: $channel.dsp,
                        meters: state.meters,
                        channelID: channel.id,
                        onCommit: { state.channelDidMutate(channel) }
                    )
                }

                neuralAndPresetStrip

                if channel.kind.isHardware {
                    selfMonitoringCard
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    inputAndHPFCard
                    noiseGateCard
                    deEsserCard
                    compressorAndLimiterCard
                }

                fxPluginRackCard

                if channel.kind.isHardware {
                    VoiceLabHistoryView(state: state, channel: channel)
                }
            }
            .padding(12)
        }
        .background(Theme.bg1)
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Image(systemName: channel.sfSymbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Color(hexString: channel.accentHex))
            Text(channel.name)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(Theme.text0)

            if case .hardwareInput(let uid, let mode) = channel.kind {
                Picker("", selection: Binding(
                    get: { uid },
                    set: { newUID in
                        channel.kind = .hardwareInput(deviceUID: newUID, inputMode: mode)
                        state.channelDidMutate(channel)
                    }
                )) {
                    ForEach(state.inputDevices) { dev in
                        Text(dev.name).tag(dev.uid)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 165)
                .controlSize(.small)

                Picker("", selection: Binding(
                    get: { mode },
                    set: { newMode in
                        channel.kind = .hardwareInput(deviceUID: uid, inputMode: newMode)
                        state.channelDidMutate(channel)
                    }
                )) {
                    ForEach(HardwareInputMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 175)
                .controlSize(.small)
            }

            Spacer()

            Button(action: {
                channel.dsp.bypassAll.toggle()
                state.channelDidMutate(channel)
            }) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(channel.dsp.bypassAll ? Theme.coral : Theme.emerald)
                        .frame(width: 7, height: 7)
                    Text(channel.dsp.bypassAll ? "DSP BYPASSED" : "DSP ACTIVE")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(channel.dsp.bypassAll ? Theme.coral.opacity(0.18) : Theme.emerald.opacity(0.15))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(channel.dsp.bypassAll ? Theme.coral : Theme.emerald, lineWidth: 1))
                .cornerRadius(6)
            }
            .buttonStyle(.plain)
        }
    }

    private var neuralAndPresetStrip: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Button(action: {
                    channel.voiceIsolationEnabled.toggle()
                    state.channelDidMutate(channel)
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "waveform.and.magnifyingglass")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Voice Isolation (ANE)")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(channel.voiceIsolationEnabled ? Theme.bg0 : Theme.text0)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(channel.voiceIsolationEnabled ? Theme.violet : Theme.bg3)
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)

                if channel.voiceIsolationEnabled {
                    Slider(
                        value: Binding(
                            get: { Double(channel.voiceIsolationStrength) },
                            set: { channel.voiceIsolationStrength = Float($0); state.channelDidMutate(channel) }
                        ),
                        in: 0.1...1.0
                    )
                    .tint(Theme.violet)
                    .frame(width: 80)
                    .controlSize(.mini)

                    Text("\(Int(channel.voiceIsolationStrength * 100))%")
                        .font(Theme.mono10)
                        .foregroundColor(Theme.violet)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Theme.bg2)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(channel.voiceIsolationEnabled ? Theme.violet.opacity(0.6) : Theme.hairline, lineWidth: 1))
            .cornerRadius(8)

            Spacer()

            Menu {
                ForEach(state.allPresets()) { p in
                    Button("\(p.name)  [\(p.tag)]") {
                        state.applyPreset(p, toChannelID: channel.id)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11))
                    Text("Preset: \(state.activePresetName)")
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9))
                }
                .foregroundColor(Theme.cyan)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Theme.cyan.opacity(0.12))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.cyan.opacity(0.4), lineWidth: 1))
                .cornerRadius(7)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private var selfMonitoringCard: some View {
        let breakdown = state.engine.latencyBreakdown(forChannel: channel.id, channelModel: channel)
        let monGainStr = channel.monitorVolume <= 0.001 ? "-∞ dB" : String(format: "%+.1f dB", ChannelModel.linearToDb(channel.monitorVolume))
        return ModuleCard(
            title: "SELF-MONITORING (INDEPENDENT OF MICFX / STREAM)",
            accent: Theme.cyan,
            badge: String(format: "MON %.1fms · MFX %.1fms", breakdown.monitorTotalMs, breakdown.micFXTotalMs)
        ) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Picker("", selection: Binding(
                        get: { channel.monitorTapMode },
                        set: {
                            channel.monitorTapMode = $0
                            state.channelDidMutate(channel)
                        }
                    )) {
                        ForEach(MonitorTapMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)

                    if !breakdown.monitorSkippedPlugins.isEmpty {
                        Text("Skips: \(breakdown.monitorSkippedPlugins.joined(separator: ", "))")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(Theme.amber)
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 8) {
                    Button(action: {
                        channel.mutedMonitor.toggle()
                        state.channelDidMutate(channel)
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: channel.mutedMonitor ? "speaker.slash.fill" : "headphones")
                                .font(.system(size: 10))
                            Text(channel.mutedMonitor ? "MON MUTED" : "MON ON")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                        }
                        .foregroundColor(channel.mutedMonitor ? Theme.bg0 : Theme.cyan)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(channel.mutedMonitor ? Theme.coral : Theme.cyan.opacity(0.14))
                        .cornerRadius(5)
                    }
                    .buttonStyle(.plain)

                    Slider(
                        value: Binding(
                            get: { Double(channel.monitorVolume) },
                            set: {
                                let prevLink = channel.linkMonitorStream
                                channel.linkMonitorStream = false
                                channel.monitorVolume = Float($0)
                                channel.linkMonitorStream = prevLink
                                state.channelDidMutate(channel)
                            }
                        ),
                        in: 0.0...1.5
                    )
                    .tint(channel.mutedMonitor ? Theme.text2 : Theme.cyan)
                    .controlSize(.mini)

                    Text("\(Int((channel.monitorVolume * 100).rounded()))% (\(monGainStr))")
                        .font(Theme.mono10)
                        .foregroundColor(Theme.text0)
                        .monospacedDigit()
                        .frame(width: 96, alignment: .trailing)
                }
            }
        }
    }

    private var inputAndHPFCard: some View {
        ModuleCard(
            title: "INPUT & 24dB/OCT HPF",
            enabled: Binding(
                get: { channel.dsp.hpfEnabled },
                set: { channel.dsp.hpfEnabled = $0; state.channelDidMutate(channel) }
            ),
            accent: Theme.coral,
            badge: channel.dsp.hpfEnabled ? "\(Int(channel.dsp.hpfFreqHz)) Hz" : "OFF"
        ) {
            StudioSliderRow(
                label: "Preamp Trim",
                value: Binding(
                    get: { channel.dsp.inputGainDb },
                    set: { channel.dsp.inputGainDb = $0; state.channelDidMutate(channel) }
                ),
                range: -12...24,
                unit: " dB",
                accent: Theme.cyan
            )
            StudioSliderRow(
                label: "HPF Rumble Cut",
                value: Binding(
                    get: { channel.dsp.hpfFreqHz },
                    set: { channel.dsp.hpfFreqHz = $0; state.channelDidMutate(channel) }
                ),
                range: 30...180,
                unit: " Hz",
                decimals: 0,
                accent: Theme.coral
            )
            HStack {
                Toggle("Phase Invert (Ø)", isOn: Binding(
                    get: { channel.dsp.phaseInvert },
                    set: { channel.dsp.phaseInvert = $0; state.channelDidMutate(channel) }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 10))
                .foregroundColor(Theme.text1)
                Spacer()
            }
        }
    }

    private var noiseGateCard: some View {
        ModuleCard(
            title: "HYSTERESIS NOISE GATE",
            enabled: Binding(
                get: { channel.dsp.gateEnabled },
                set: { channel.dsp.gateEnabled = $0; state.channelDidMutate(channel) }
            ),
            accent: Theme.emerald,
            badge: "\(Int(channel.dsp.gateThresholdDb)) dB"
        ) {
            StudioSliderRow(
                label: "Threshold",
                value: Binding(
                    get: { channel.dsp.gateThresholdDb },
                    set: { channel.dsp.gateThresholdDb = $0; state.channelDidMutate(channel) }
                ),
                range: -70...(-15),
                unit: " dB",
                decimals: 0,
                accent: Theme.emerald
            )
            StudioSliderRow(
                label: "Attenuation Floor",
                value: Binding(
                    get: { channel.dsp.gateRangeDb },
                    set: { channel.dsp.gateRangeDb = $0; state.channelDidMutate(channel) }
                ),
                range: -60...0,
                unit: " dB",
                decimals: 0,
                accent: Theme.emerald
            )
            LiveGateGRView(meters: state.meters, channelID: channel.id)
        }
    }

    private var deEsserCard: some View {
        ModuleCard(
            title: "SPLIT-BAND DE-ESSER",
            enabled: Binding(
                get: { channel.dsp.deesserEnabled },
                set: { channel.dsp.deesserEnabled = $0; state.channelDidMutate(channel) }
            ),
            accent: Theme.violet,
            badge: String(format: "%.1f kHz", channel.dsp.deesserFreqHz / 1000.0)
        ) {
            StudioSliderRow(
                label: "Sibilance Freq",
                value: Binding(
                    get: { channel.dsp.deesserFreqHz },
                    set: { channel.dsp.deesserFreqHz = $0; state.channelDidMutate(channel) }
                ),
                range: 4500...9500,
                unit: " Hz",
                decimals: 0,
                accent: Theme.violet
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
                accent: Theme.violet
            )
            LiveDeEsserGRView(meters: state.meters, channelID: channel.id)
        }
    }

    private var compressorAndLimiterCard: some View {
        ModuleCard(
            title: "VOCAL COMP & CLIPGUARD",
            enabled: Binding(
                get: { channel.dsp.compEnabled },
                set: { channel.dsp.compEnabled = $0; state.channelDidMutate(channel) }
            ),
            accent: Theme.amber,
            badge: String(format: "%.1f:1", channel.dsp.compRatio)
        ) {
            StudioSliderRow(
                label: "Threshold",
                value: Binding(
                    get: { channel.dsp.compThresholdDb },
                    set: { channel.dsp.compThresholdDb = $0; state.channelDidMutate(channel) }
                ),
                range: -36...(-4),
                unit: " dB",
                decimals: 0,
                accent: Theme.amber
            )
            HStack(spacing: 8) {
                StudioSliderRow(
                    label: "Ratio",
                    value: Binding(
                        get: { channel.dsp.compRatio },
                        set: { channel.dsp.compRatio = $0; state.channelDidMutate(channel) }
                    ),
                    range: 1.2...10.0,
                    unit: ":1",
                    decimals: 1,
                    accent: Theme.amber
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
                    accent: Theme.amber
                )
            }
            LiveCompLimGRView(meters: state.meters, channelID: channel.id)
        }
    }

    private var fxPluginRackCard: some View {
        ModuleCard(title: "AU & VST3 FX RACK", accent: Theme.cyan, badge: "\(channel.fxSlots.count)") {
            VStack(spacing: 5) {
                if channel.fxSlots.isEmpty {
                    HStack {
                        Text("AU (.component) & VST3 (.vst3)")
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text2)
                        Spacer()
                        Button("+ Add Plugin", action: onOpenPluginBrowser)
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.cyan)
                            .controlSize(.small)
                    }
                } else {
                    ForEach(channel.fxSlots) { slot in
                        HStack(spacing: 8) {
                            Button(action: { state.toggleFXSlotBypass(channelID: channel.id, slotID: slot.id) }) {
                                Circle()
                                    .fill(slot.bypassed ? Theme.text2.opacity(0.35) : Theme.emerald)
                                    .frame(width: 8, height: 8)
                            }
                            .buttonStyle(.plain)

                            Text(slot.plugin.format.rawValue)
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundColor(slot.plugin.format == .audioUnit ? Theme.cyan : Theme.violet)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Theme.bg0)
                                .cornerRadius(3)

                            Text(slot.plugin.name)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(slot.bypassed ? Theme.text2 : Theme.text0)

                            Text(slot.plugin.vendor)
                                .font(.system(size: 10))
                                .foregroundColor(Theme.text2)

                            Spacer()

                            Button("Open UI") {
                                state.openPluginUI(channelID: channel.id, slotID: slot.id)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            Button(action: { state.removeFXSlot(channelID: channel.id, slotID: slot.id) }) {
                                Image(systemName: "trash")
                                    .font(.system(size: 10))
                                    .foregroundColor(Theme.coral)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Theme.bg1)
                        .cornerRadius(6)
                    }
                    HStack {
                        Spacer()
                        Button("+ Add Plugin", action: onOpenPluginBrowser)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}
