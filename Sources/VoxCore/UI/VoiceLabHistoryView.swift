import SwiftUI

private struct RecordElapsedLabel: View {
    @ObservedObject var telemetry: VoiceLabTelemetry
    let duration: Double

    var body: some View {
        Text(String(format: "%.1f / %.0fs", telemetry.recordElapsedSeconds, duration))
            .font(Theme.mono11)
            .foregroundColor(Theme.coral)
            .monospacedDigit()
    }
}

private struct AuditionLiveMeterLabel: View {
    @ObservedObject var telemetry: VoiceLabTelemetry

    var body: some View {
        HStack(spacing: 8) {
            Text(telemetry.auditionPeakDb <= -90 ? "Pk --" : String(format: "Pk %.1f", telemetry.auditionPeakDb))
            Text(telemetry.auditionLufs <= -69 ? "LUFS --" : String(format: "LUFS %.1f", telemetry.auditionLufs))
        }
        .font(Theme.mono10)
        .foregroundColor(Theme.cyan)
        .monospacedDigit()
    }
}

/// Dedicated full-height Voice Lab workspace:
/// Live recording waveform, scrubbable Raw / Processed / Audition lanes,
/// live preset re-auditioning on saved `raw.wav`, and clean 76pt take cards.
public struct VoiceLabHistoryView: View {
    @ObservedObject var state: AppState
    let channel: ChannelModel

    @State private var copiedTakeID: String? = nil
    @State private var renameTarget: VoiceLabTake? = nil
    @State private var editingLabel: String = ""
    @State private var editingNotes: String = ""

    private var selectedTake: VoiceLabTake? {
        guard let id = state.selectedTakeID else { return state.voiceLabTakes.first }
        return state.voiceLabTakes.first { $0.id == id }
    }

    private var compareTake: VoiceLabTake? {
        guard let id = state.compareTakeID, id != selectedTake?.id else { return nil }
        return state.voiceLabTakes.first { $0.id == id }
    }

    private var activeSourceSlot: VoiceLabRecorder.PlaybackSlot {
        state.voiceLabPlaybackSlot
    }

    private static let rowDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    public init(state: AppState, channel: ChannelModel) {
        self.state = state
        self.channel = channel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            transportBar

            if let msg = state.voiceLabStatusMessage {
                Text(msg)
                    .font(Theme.mono10)
                    .foregroundColor(Theme.amber)
            }

            if state.isVoiceLabRecording {
                LiveRecordingWaveformView(telemetry: state.voiceLabTelemetry)
            } else if let take = selectedTake {
                waveformSection(take)
                auditionControlsStrip(take)
                metricsStrip(take)
                if let b = compareTake {
                    comparePanel(takeA: take, takeB: b)
                }
            } else {
                emptyState
            }

            if !state.voiceLabTakes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Takes")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.text1)
                        Text("\(state.voiceLabTakes.count)")
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text2)
                        Spacer()
                    }
                    historyList
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.windowBg)
        .popover(item: $renameTarget, arrowEdge: .trailing) { take in
            VStack(alignment: .leading, spacing: 10) {
                Text("Edit Take Details")
                    .font(.system(size: 12, weight: .semibold))
                TextField("Label", text: $editingLabel)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
                TextField("Notes", text: $editingNotes)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
                HStack {
                    Spacer()
                    Button("Save") {
                        state.updateVoiceLabTakeMetadata(id: take.id, label: editingLabel, notes: editingNotes)
                        renameTarget = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.cyan)
                    .controlSize(.small)
                }
            }
            .padding(12)
            .background(Theme.raisedSurface)
        }
    }

    // MARK: - 44pt Liquid Glass Transport Bar

    private var transportBar: some View {
        HStack(spacing: 10) {
            Button(action: { state.toggleVoiceLabRecord() }) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(state.isVoiceLabRecording ? Theme.coral : Theme.coral.opacity(0.9))
                        .frame(width: 8, height: 8)
                    Text(state.isVoiceLabRecording ? "Stop" : "Record")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(state.isVoiceLabRecording ? Theme.windowBg : Theme.text0)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    state.isVoiceLabRecording ? Theme.coral : Theme.controlSurface,
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)

            if state.isVoiceLabRecording {
                RecordElapsedLabel(telemetry: state.voiceLabTelemetry, duration: state.voiceLabDurationSeconds)
            } else {
                Picker("", selection: $state.voiceLabDurationSeconds) {
                    Text("5s").tag(5.0)
                    Text("10s").tag(10.0)
                    Text("15s").tag(15.0)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 118)
                .controlSize(.small)
            }

            Divider().frame(height: 18).overlay(Theme.hairline)

            if selectedTake != nil && !state.isVoiceLabRecording {
                // Source switcher: Raw | Processed | Audition
                Picker("", selection: Binding(
                    get: {
                        switch activeSourceSlot {
                        case .takeARaw, .takeBRaw: return VoiceLabRecorder.PlaybackSlot.takeARaw
                        case .takeAAudition: return VoiceLabRecorder.PlaybackSlot.takeAAudition
                        default: return VoiceLabRecorder.PlaybackSlot.takeAProcessed
                        }
                    },
                    set: { slot in
                        if state.voiceLabPlaying {
                            state.switchVoiceLabSlotLive(slot)
                        } else {
                            state.playOrSwitchVoiceLab(slot: slot)
                        }
                    }
                )) {
                    Text("Raw").tag(VoiceLabRecorder.PlaybackSlot.takeARaw)
                    Text("Processed").tag(VoiceLabRecorder.PlaybackSlot.takeAProcessed)
                    Text("Audition").tag(VoiceLabRecorder.PlaybackSlot.takeAAudition)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 224)
                .controlSize(.small)

                Button {
                    state.playOrSwitchVoiceLab(slot: activeSourceSlot)
                } label: {
                    Image(systemName: state.voiceLabPlaying ? "stop.fill" : "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(state.voiceLabPlaying ? Theme.windowBg : Theme.text0)
                        .frame(width: 28, height: 26)
                        .background(
                            state.voiceLabPlaying ? Theme.cyan : Theme.controlSurface,
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.space, modifiers: [])

                Button {
                    state.setVoiceLabLoop(!state.voiceLabLoopEnabled)
                } label: {
                    Image(systemName: "repeat")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(state.voiceLabLoopEnabled ? Theme.cyan : Theme.text2)
                        .frame(width: 28, height: 26)
                        .background(
                            state.voiceLabLoopEnabled ? Theme.cyan.opacity(0.16) : Theme.controlSurface,
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .keyboardShortcut("l", modifiers: [])
                .help("Toggle Loop (L)")
            }

            Spacer()

            Button {
                state.openRecordingsFolder()
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.text1)
                    .frame(width: 28, height: 26)
            }
            .buttonStyle(.plain)
            .help(state.voiceLabStore.directory.path)
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .voxGlass(radius: 12)
    }

    // MARK: - Dual Synchronized Waveforms

    private func waveformSection(_ take: VoiceLabTake) -> some View {
        let isAudition = (activeSourceSlot == .takeAAudition)
        let lowerBuckets = isAudition && !state.voiceLabAuditionWaveform.isEmpty
            ? state.voiceLabAuditionWaveform
            : state.voiceLabProcWaveform
        let lowerAccent = isAudition ? Theme.cyan : Theme.emerald
        let lowerLabel = isAudition ? "AUDITION" : "PROCESSED"
        let lowerBadge = isAudition
            ? state.voiceLabAuditionPresetName
            : take.snapshot.dsp.activePresetName

        return VStack(spacing: 8) {
            ScrubbableWaveformLane(
                label: "RAW",
                accent: Theme.silver,
                buckets: state.voiceLabRawWaveform,
                badgeText: String(format: "%.1fs", take.snapshot.durationSeconds),
                telemetry: state.voiceLabTelemetry,
                isPlaying: state.voiceLabPlaying,
                loopEnabled: state.voiceLabLoopEnabled,
                loopStart: state.voiceLabLoopStart,
                loopEnd: state.voiceLabLoopEnd,
                onSeek: { state.seekVoiceLab(toFraction: $0) }
            )

            ScrubbableWaveformLane(
                label: lowerLabel,
                accent: lowerAccent,
                buckets: lowerBuckets,
                badgeText: lowerBadge,
                telemetry: state.voiceLabTelemetry,
                isPlaying: state.voiceLabPlaying,
                loopEnabled: state.voiceLabLoopEnabled,
                loopStart: state.voiceLabLoopStart,
                loopEnd: state.voiceLabLoopEnd,
                onSeek: { state.seekVoiceLab(toFraction: $0) }
            )
        }
    }

    // MARK: - Live Preset Re-Audition Controls (116pt)

    private func auditionControlsStrip(_ take: VoiceLabTake) -> some View {
        let dsp = state.voiceLabAuditionDSP
        let eq0 = dsp.eqBands.indices.contains(0)
        let eq2 = dsp.eqBands.indices.contains(2)
        let eq3 = dsp.eqBands.indices.contains(3)

        return VStack(spacing: 8) {
            // Preset Pill Bar + Apply to Live Mic
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(state.allPresets()) { preset in
                            let selected = state.voiceLabAuditionPresetName == preset.name
                            Button {
                                state.selectAuditionPreset(preset)
                                if state.voiceLabPlaybackSlot != .takeAAudition {
                                    state.switchVoiceLabSlotLive(.takeAAudition)
                                }
                            } label: {
                                Text(preset.name.replacingOccurrences(of: "SM7B ", with: ""))
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundColor(selected ? Theme.windowBg : Theme.text0)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(selected ? Theme.cyan : Theme.controlSurface, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if state.canUndoLiveMicApply {
                    Button("Undo") {
                        state.undoApplyAuditionToLiveMic()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button {
                    state.applyAuditionToLiveMic(channelID: channel.id)
                } label: {
                    Text("Apply to Live Mic")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.windowBg)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Theme.cyan, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.leading, 4)
            }

            // 5 Compact Audition Knobs + ANE Toggle + Live Audition Meters
            HStack(spacing: 12) {
                StudioKnob(
                    label: "Gain",
                    value: Binding(
                        get: { state.voiceLabAuditionDSP.inputGainDb },
                        set: {
                            var d = state.voiceLabAuditionDSP
                            d.inputGainDb = $0
                            state.updateAuditionDSP(d)
                        }
                    ),
                    range: -12...24,
                    defaultValue: 0,
                    unit: " dB",
                    decimals: 1,
                    accent: Theme.cyan,
                    size: 36,
                    bipolar: true
                )
                StudioKnob(
                    label: "Warmth",
                    value: Binding(
                        get: { eq0 ? state.voiceLabAuditionDSP.eqBands[0].gainDb : 0 },
                        set: {
                            var d = state.voiceLabAuditionDSP
                            if d.eqBands.indices.contains(0) { d.eqEnabled = true; d.eqBands[0].enabled = true; d.eqBands[0].gainDb = $0 }
                            state.updateAuditionDSP(d)
                        }
                    ),
                    range: -12...12,
                    defaultValue: 0,
                    unit: " dB",
                    decimals: 1,
                    accent: Theme.cyan,
                    size: 36,
                    bipolar: true
                )
                StudioKnob(
                    label: "Presence",
                    value: Binding(
                        get: { eq2 ? state.voiceLabAuditionDSP.eqBands[2].gainDb : 0 },
                        set: {
                            var d = state.voiceLabAuditionDSP
                            if d.eqBands.indices.contains(2) { d.eqEnabled = true; d.eqBands[2].enabled = true; d.eqBands[2].gainDb = $0 }
                            state.updateAuditionDSP(d)
                        }
                    ),
                    range: -12...12,
                    defaultValue: 0,
                    unit: " dB",
                    decimals: 1,
                    accent: Theme.emerald,
                    size: 36,
                    bipolar: true
                )
                StudioKnob(
                    label: "Air",
                    value: Binding(
                        get: { eq3 ? state.voiceLabAuditionDSP.eqBands[3].gainDb : 0 },
                        set: {
                            var d = state.voiceLabAuditionDSP
                            if d.eqBands.indices.contains(3) { d.eqEnabled = true; d.eqBands[3].enabled = true; d.eqBands[3].gainDb = $0 }
                            state.updateAuditionDSP(d)
                        }
                    ),
                    range: -12...12,
                    defaultValue: 0,
                    unit: " dB",
                    decimals: 1,
                    accent: Theme.violet,
                    size: 36,
                    bipolar: true
                )
                StudioKnob(
                    label: "Comp",
                    value: Binding(
                        get: { state.voiceLabAuditionDSP.compThresholdDb },
                        set: {
                            var d = state.voiceLabAuditionDSP
                            d.compEnabled = true
                            d.compThresholdDb = $0
                            state.updateAuditionDSP(d)
                        }
                    ),
                    range: -36...(-4),
                    defaultValue: -18,
                    unit: " dB",
                    decimals: 0,
                    accent: Theme.amber,
                    size: 36,
                    invertedDisplay: true
                )

                Divider().frame(height: 44).overlay(Theme.hairline)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("ANE", isOn: Binding(
                        get: { state.voiceLabAuditionANEEnabled },
                        set: { state.updateAuditionDSP(state.voiceLabAuditionDSP, voiceIsolationEnabled: $0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11, weight: .medium))

                    if state.voiceLabAuditionANEUnavailable {
                        Text("ANE N/A")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(Theme.amber)
                    } else if activeSourceSlot == .takeAAudition {
                        AuditionLiveMeterLabel(telemetry: state.voiceLabTelemetry)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
    }

    // MARK: - 40pt Metrics Strip

    private func metricsStrip(_ take: VoiceLabTake) -> some View {
        let raw = take.snapshot.metrics.raw
        let isAudition = (activeSourceSlot == .takeAAudition)
        let activeMetrics = (isAudition ? state.voiceLabAuditionMetrics : nil) ?? take.snapshot.metrics.processed
        let accent = isAudition ? Theme.cyan : Theme.emerald

        return VStack(spacing: 3) {
            metricRow("Raw", m: raw, color: Theme.silver)
            metricRow(isAudition ? "Audition" : "Processed", m: activeMetrics, color: accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
    }

    private func metricRow(_ label: String, m: VoiceLabChannelMetrics, color: Color) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(color)
                .frame(width: 60, alignment: .leading)
            Text(String(format: "LUFS %.1f", m.integratedLufs))
            Text(String(format: "TP %.1f dBTP", m.truePeakDbTP))
            Text(String(format: "Pk %.1f dBFS", m.peakDb))
            Text(String(format: "SNR %.0f dB", m.snrDb))
            Text(String(format: "<70Hz %.1f%%", m.sub70HzPct))
            Spacer(minLength: 0)
        }
        .font(Theme.mono10)
        .foregroundColor(Theme.text1)
        .monospacedDigit()
    }

    // MARK: - Compare Panel

    private func comparePanel(takeA: VoiceLabTake, takeB: VoiceLabTake) -> some View {
        let diffs = VoiceLabTakeSnapshot.diffDSP(from: takeA.snapshot, to: takeB.snapshot)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Compare")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.violet)
                compareSlotButton("A Raw", slot: .takeARaw, accent: Theme.silver)
                compareSlotButton("A Proc", slot: .takeAProcessed, accent: Theme.emerald)
                compareSlotButton("B Raw", slot: .takeBRaw, accent: Theme.amber)
                compareSlotButton("B Proc", slot: .takeBProcessed, accent: Theme.violet)
                Spacer()
                Button("Clear") { state.toggleCompareTake(takeB) }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Theme.text2)
            }
            if !diffs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(diffs) { d in
                            Text(d.summary)
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundColor(Theme.amber)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.amber.opacity(0.12), in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(Theme.recessedTrack, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.violet.opacity(0.4), lineWidth: 0.75))
    }

    private func compareSlotButton(_ title: String, slot: VoiceLabRecorder.PlaybackSlot, accent: Color) -> some View {
        let active = state.voiceLabPlaying && state.voiceLabPlaybackSlot == slot
        return Button(title) { state.playOrSwitchVoiceLab(slot: slot) }
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(active ? Theme.windowBg : accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(active ? accent : Theme.controlSurface, in: Capsule())
            .buttonStyle(.plain)
    }

    // MARK: - 76pt Three-Line Take Cards

    private var historyList: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(state.voiceLabTakes) { take in
                    takeCard(take)
                }
            }
        }
    }

    private func takeCard(_ take: VoiceLabTake) -> some View {
        let isSelected = (selectedTake?.id == take.id)
        let isCompare = (state.compareTakeID == take.id)
        let s = take.snapshot
        let dSnr = s.metrics.processed.snrDb - s.metrics.raw.snrDb
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                // Line 1: Take name, timestamp, duration, preset badge
                HStack(spacing: 8) {
                    Text(s.label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Theme.text0)
                        .lineLimit(1)
                    Text(Self.rowDateFormatter.string(from: s.createdAt))
                        .font(Theme.mono10)
                        .foregroundColor(Theme.text2)
                    Text(String(format: "%.1fs", s.durationSeconds))
                        .font(Theme.mono10)
                        .foregroundColor(Theme.text2)
                    Text(s.dsp.activePresetName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Theme.cyan)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1.5)
                        .background(Theme.cyan.opacity(0.14), in: Capsule())
                        .lineLimit(1)
                }

                // Line 2: Compact DSP/plugin chips
                HStack(spacing: 5) {
                    if s.dsp.settings.hpfEnabled {
                        snapshotChip("HPF \(Int(s.dsp.settings.hpfFreqHz)) Hz")
                    }
                    if s.dsp.settings.compEnabled {
                        snapshotChip(String(format: "Comp %.1f:1", s.dsp.settings.compRatio))
                    }
                    if s.dsp.voiceIsolationEnabled {
                        snapshotChip("ANE \(Int((s.dsp.voiceIsolationStrength * 100).rounded()))%", color: Theme.violet)
                    }
                    if !s.plugins.isEmpty {
                        snapshotChip("\(s.plugins.count) FX", color: Theme.cyan)
                    }
                    if s.dsp.bypassAll {
                        snapshotChip("Bypassed", color: Theme.amber)
                    }
                }

                // Line 3: Acoustic metrics
                Text(String(
                    format: "%.1f LUFS  ·  %.1f dBTP  ·  SNR %+.0f dB  ·  <70Hz %.1f%% → %.1f%%",
                    s.metrics.processed.integratedLufs,
                    s.metrics.processed.truePeakDbTP,
                    dSnr,
                    s.metrics.raw.sub70HzPct,
                    s.metrics.processed.sub70HzPct
                ))
                .font(Theme.mono10)
                .foregroundColor(Theme.text1)
                .monospacedDigit()
                .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button(isCompare ? "B ✓" : "Compare") {
                state.toggleCompareTake(take)
            }
            .buttonStyle(.bordered)
            .tint(isCompare ? Theme.violet : nil)
            .controlSize(.small)
            .disabled(isSelected)

            Menu {
                Button("Rename / Notes…") {
                    editingLabel = s.label
                    editingNotes = s.notes
                    renameTarget = take
                }
                Button("Restore DSP to Live Mic") {
                    state.restoreDSPFromTake(take, toChannelID: channel.id)
                }
                Divider()
                Button("Reveal in Finder") { state.revealTakeInFinder(take) }
                Button(copiedTakeID == take.id ? "Copied Path" : "Copy Folder Path") {
                    state.copyTakePath(take)
                    copiedTakeID = take.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if copiedTakeID == take.id { copiedTakeID = nil }
                    }
                }
                Divider()
                Button("Delete", role: .destructive) { state.deleteVoiceLabTake(id: take.id) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.text1)
                    .frame(width: 26, height: 26)
                    .background(Theme.controlSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: 74)
        .background(isSelected ? Theme.raisedSurface : Theme.deckBg, in: shape)
        .overlay(
            shape.strokeBorder(
                isSelected ? Theme.cyan.opacity(0.65) : (isCompare ? Theme.violet.opacity(0.55) : Theme.hairline),
                lineWidth: isSelected ? 1.25 : 0.75
            )
        )
        .contentShape(shape)
        .onTapGesture {
            state.selectVoiceLabTake(take)
        }
    }

    private func snapshotChip(_ text: String, color: Color = Theme.text1) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundColor(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Theme.controlSurface.opacity(0.8), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.system(size: 26, weight: .medium))
                .foregroundColor(Theme.text2)
            Text("No saved takes")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.text1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 220)
        .background(Theme.recessedTrack, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
    }
}
