import SwiftUI

private struct PresetPillFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth > 0 && rowWidth + horizontalSpacing + size.width > maxWidth {
                maxRowWidth = max(maxRowWidth, rowWidth)
                totalHeight += rowHeight + verticalSpacing
                rowWidth = size.width
                rowHeight = size.height
            } else {
                rowWidth = rowWidth == 0 ? size.width : rowWidth + horizontalSpacing + size.width
                rowHeight = max(rowHeight, size.height)
            }
        }
        maxRowWidth = max(maxRowWidth, rowWidth)
        totalHeight += rowHeight
        return CGSize(width: maxWidth.isFinite ? maxWidth : maxRowWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct RecordElapsedLabel: View {
    @ObservedObject var telemetry: VoiceLabTelemetry
    let duration: Double

    var body: some View {
        Text(String(format: "%.1f / %.0fs", telemetry.recordElapsedSeconds, duration))
            .font(Theme.mono10)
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

/// Master-Detail Voice Lab workspace (mixer strips stay visible on the far left!):
/// - Left sidebar (224 pt): Record controls + scrollable saved Recordings list
/// - Right detail pane: Selected take waveforms, non-clipping live preset audition card, knobs & metrics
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
        HStack(spacing: 0) {
            recordingsSidebar
                .frame(width: 204)
                .background(Theme.deckBg.opacity(0.75))
                .overlay(Rectangle().fill(Theme.hairline).frame(width: 0.75), alignment: .trailing)

            detailPane
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(Theme.windowBg)
        }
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

    // MARK: - Secondary Left Sidebar: Record + Takes List

    private var recordingsSidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Button(action: { state.toggleVoiceLabRecord() }) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(state.isVoiceLabRecording ? Theme.windowBg : Theme.coral)
                                .frame(width: 8, height: 8)
                            Text(state.isVoiceLabRecording ? "Stop" : "Record")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundColor(state.isVoiceLabRecording ? Theme.windowBg : Theme.text0)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            state.isVoiceLabRecording ? Theme.coral : Theme.controlSurface,
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .help(state.isVoiceLabRecording
                        ? "Stop recording and save raw.wav, processed.wav & snapshot.json"
                        : "Record a synchronized Raw + Processed voice test take")

                    Button {
                        state.openRecordingsFolder()
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 12))
                            .foregroundColor(Theme.text1)
                            .frame(width: 28, height: 28)
                            .background(Theme.controlSurface.opacity(0.75), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Open Voice Lab recordings folder in Finder")
                }

                if state.isVoiceLabRecording {
                    HStack {
                        RecordElapsedLabel(telemetry: state.voiceLabTelemetry, duration: state.voiceLabDurationSeconds)
                        Spacer()
                        Text("REC")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(Theme.coral)
                    }
                    .padding(.horizontal, 4)
                } else {
                    Picker("", selection: $state.voiceLabDurationSeconds) {
                        Text("5s").tag(5.0)
                        Text("10s").tag(10.0)
                        Text("15s").tag(15.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .help("Maximum length for the next recorded test take")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)

            HStack {
                Text("Recordings")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.text1)
                Spacer()
                Text("\(state.voiceLabTakes.count)")
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text2)
            }
            .padding(.horizontal, 14)

            Divider().overlay(Theme.hairline)

            if state.voiceLabTakes.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .font(.system(size: 20))
                        .foregroundColor(Theme.text2)
                    Text("No takes yet")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.text2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(state.voiceLabTakes) { take in
                            takeSidebarRow(take)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private func takeSidebarRow(_ take: VoiceLabTake) -> some View {
        let isSelected = (selectedTake?.id == take.id)
        let isCompare = (state.compareTakeID == take.id)
        let s = take.snapshot
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2)
                .fill(isSelected ? Theme.cyan : (isCompare ? Theme.violet : Color.clear))
                .frame(width: 3)
                .padding(.vertical, 8)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(s.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isSelected ? Theme.text0 : Theme.text1)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if isCompare {
                        Text("B")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(Theme.windowBg)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Theme.violet, in: Capsule())
                    }
                    Menu {
                        Button(isCompare ? "Clear Compare B" : "Compare as Take B") {
                            state.toggleCompareTake(take)
                        }
                        .disabled(isSelected)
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
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(Theme.text2)
                            .frame(width: 18, height: 18)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Take actions — compare, rename, restore DSP, reveal in Finder, copy path, or delete")
                }

                HStack(spacing: 5) {
                    Text(Self.rowDateFormatter.string(from: s.createdAt))
                    Text("·")
                    Text(String(format: "%.1fs", s.durationSeconds))
                }
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundColor(Theme.text2)

                HStack(spacing: 5) {
                    Text(s.dsp.activePresetName.replacingOccurrences(of: "SM7B ", with: ""))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(Theme.cyan)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Theme.cyan.opacity(0.14), in: Capsule())
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(String(format: "%.1f LUFS", s.metrics.processed.integratedLufs))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(Theme.text2)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
        }
        .background(isSelected ? Theme.raisedSurface : Theme.deckBg.opacity(0.45), in: shape)
        .overlay(
            shape.strokeBorder(
                isSelected ? Theme.cyan.opacity(0.55) : (isCompare ? Theme.violet.opacity(0.45) : Theme.hairline),
                lineWidth: isSelected ? 1.1 : 0.6
            )
        )
        .contentShape(shape)
        .onTapGesture {
            state.selectVoiceLabTake(take)
        }
        .help("Click to inspect & audition '\(s.label)'")
    }

    // MARK: - Right Detail Pane

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if state.isVoiceLabRecording {
                    LiveRecordingWaveformView(telemetry: state.voiceLabTelemetry)
                } else if let take = selectedTake {
                    detailHeaderAndTransport(take)

                    if let msg = state.voiceLabStatusMessage {
                        Text(msg)
                            .font(Theme.mono10)
                            .foregroundColor(Theme.amber)
                    }

                    waveformSection(take)
                    auditionControlsCard(take)
                    metricsStrip(take)

                    if let b = compareTake {
                        comparePanel(takeA: take, takeB: b)
                    }
                } else {
                    emptyState
                }
            }
            .padding(16)
        }
    }

    private func detailHeaderAndTransport(_ take: VoiceLabTake) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(take.snapshot.label)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.text0)
                    .lineLimit(1)
                Text(take.snapshot.dsp.activePresetName.replacingOccurrences(of: "SM7B ", with: ""))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Theme.cyan)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Theme.cyan.opacity(0.14), in: Capsule())
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(Self.rowDateFormatter.string(from: take.snapshot.createdAt))
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text2)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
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
                .frame(maxWidth: 230)
                .controlSize(.small)
                .help("Switch live between original Raw input, saved Processed take, or live Audition preset")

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
                .help("Play or stop the selected take on your headphones (Space)")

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
                .help("Toggle seamless looping playback (L)")

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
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

    // MARK: - Non-Clipping Live Preset Audition Card

    private func auditionControlsCard(_ take: VoiceLabTake) -> some View {
        let dsp = state.voiceLabAuditionDSP
        let eq0 = dsp.eqBands.indices.contains(0)
        let eq2 = dsp.eqBands.indices.contains(2)
        let eq3 = dsp.eqBands.indices.contains(3)

        return VStack(alignment: .leading, spacing: 10) {
            // Row 1: Title + Undo + Apply to Live Mic (separate from pills so zero clipping ever!)
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ProAudioGlyph(kind: .eq, color: Theme.cyan, size: 13)
                    Text("Live Preset Audition")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.text0)
                }
                Spacer()
                if state.canUndoLiveMicApply {
                    Button("Undo") {
                        state.undoApplyAuditionToLiveMic()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Revert the last Apply to Live Mic change")
                }

                Button {
                    state.applyAuditionToLiveMic(channelID: channel.id)
                } label: {
                    Text("Apply to Live Mic")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.windowBg)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Theme.cyan, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Copy these audition DSP & Voice Isolation settings directly to your live mic (keeps faders & monitor tap mode)")
            }

            // Row 2: Wrapping flow grid so every preset pill is always 100% visible with zero right-edge clipping
            PresetPillFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(state.allPresets()) { preset in
                    let selected = state.voiceLabAuditionPresetName == preset.name
                    let chipLabel = preset.name
                        .replacingOccurrences(of: "SM7B ", with: "")
                        .replacingOccurrences(of: " Hardware Chain", with: "")
                    Button {
                        state.selectAuditionPreset(preset)
                        if state.voiceLabPlaybackSlot != .takeAAudition {
                            state.switchVoiceLabSlotLive(.takeAAudition)
                        }
                    } label: {
                        Text(chipLabel)
                            .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                            .foregroundColor(selected ? Theme.windowBg : Theme.text0)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background(selected ? Theme.cyan : Theme.controlSurface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Re-process this take's raw.wav live through '\(preset.name)'")
                }
            }

            // Row 3: 5 Compact Audition Knobs + ANE Toggle + Live Audition Meters
            HStack(spacing: 0) {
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
                    size: 38,
                    bipolar: true
                )
                .frame(maxWidth: .infinity)
                .help("Preview input preamp trim on this take")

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
                    size: 38,
                    bipolar: true
                )
                .frame(maxWidth: .infinity)
                .help("Preview low-shelf chest warmth on this take")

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
                    size: 38,
                    bipolar: true
                )
                .frame(maxWidth: .infinity)
                .help("Preview vocal clarity around 3.6 kHz on this take")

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
                    size: 38,
                    bipolar: true
                )
                .frame(maxWidth: .infinity)
                .help("Preview high-shelf sheen above 9.5 kHz on this take")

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
                    size: 38,
                    invertedDisplay: true
                )
                .frame(maxWidth: .infinity)
                .help("Preview broadcast compression threshold on this take")

                Divider().frame(height: 44).overlay(Theme.hairline).padding(.horizontal, 8)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("ANE", isOn: Binding(
                        get: { state.voiceLabAuditionANEEnabled },
                        set: { state.updateAuditionDSP(state.voiceLabAuditionDSP, voiceIsolationEnabled: $0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11, weight: .medium))
                    .help("Run Apple Neural Engine Voice Isolation offline pass on this take")

                    if state.voiceLabAuditionANEUnavailable {
                        Text("ANE N/A")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(Theme.amber)
                    } else if activeSourceSlot == .takeAAudition {
                        AuditionLiveMeterLabel(telemetry: state.voiceLabTelemetry)
                    }
                }
                .frame(width: 82, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
    }

    // MARK: - Metrics Strip

    private func metricsStrip(_ take: VoiceLabTake) -> some View {
        let raw = take.snapshot.metrics.raw
        let isAudition = (activeSourceSlot == .takeAAudition)
        let activeMetrics = (isAudition ? state.voiceLabAuditionMetrics : nil) ?? take.snapshot.metrics.processed
        let accent = isAudition ? Theme.cyan : Theme.emerald

        return VStack(spacing: 4) {
            metricRow("Raw", m: raw, color: Theme.silver)
            metricRow(isAudition ? "Audition" : "Processed", m: activeMetrics, color: accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
        .help("Acoustic loudness, true peak, signal-to-noise ratio, and sub-70 Hz rumble measurements")
    }

    private func metricRow(_ label: String, m: VoiceLabChannelMetrics, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(color)
                .frame(width: 56, alignment: .leading)
            Text(String(
                format: "LUFS %.1f · TP %.1f · Pk %.1f · SNR %.0fdB · <70Hz %.0f%%",
                m.integratedLufs, m.truePeakDbTP, m.peakDb, m.snrDb, m.sub70HzPct
            ))
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundColor(Theme.text1)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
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

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 28, weight: .medium))
                .foregroundColor(Theme.text2)
            Text("Record a take to start auditioning")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.text1)
            Text("Click Record in the left sidebar — raw & processed WAVs stay saved here for instant A/B.")
                .font(.system(size: 11))
                .foregroundColor(Theme.text2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 280)
        .background(Theme.recessedTrack, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
    }
}
