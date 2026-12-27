import SwiftUI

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

/// Master-Detail Voice Lab workspace reusing the exact machined-graphite Pedalboard.
/// - At R >= 644: keeps the 204pt recordings sidebar.
/// - Below 644: moves Record, duration & Recordings popover into a 36pt top bar.
/// - At D >= 960: two columns (waveforms + presets + metrics left, Pedalboard right).
public struct VoiceLabHistoryView: View {
    @ObservedObject var state: AppState
    let channel: ChannelModel

    @State private var copiedTakeID: String? = nil
    @State private var renameTarget: VoiceLabTake? = nil
    @State private var editingLabel: String = ""
    @State private var editingNotes: String = ""
    @State private var expandedStage: ChainStage? = nil
    @State private var showRecordingsPopover: Bool = false
    @State private var showMorePresetsPopover: Bool = false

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

    private var targetMic: ChannelModel? {
        state.primaryHardwareChannel()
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
        GeometryReader { geo in
            let r = geo.size.width
            let showSidebar = r >= 644
            let detailWidth = showSidebar ? max(300, r - 204) : r

            HStack(spacing: 0) {
                if showSidebar {
                    recordingsSidebar
                        .frame(width: 204)
                        .background(Theme.deckBg.opacity(0.75))
                        .overlay(Rectangle().fill(Theme.hairline).frame(width: 0.75), alignment: .trailing)
                }

                detailPane(showSidebar: showSidebar, detailWidth: detailWidth)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(Theme.windowBg)
            }
        }
        .tint(Theme.accent)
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
                    .tint(Theme.accent)
                    .controlSize(.small)
                }
            }
            .padding(12)
            .background(Theme.raisedSurface)
        }
    }

    // MARK: - Compact 36pt Top Bar (R < 644)

    private var compactTopBar: some View {
        HStack(spacing: 8) {
            Button(action: { state.toggleVoiceLabRecord() }) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(state.isVoiceLabRecording ? Theme.windowBg : Theme.coral)
                        .frame(width: 7, height: 7)
                    Text(state.isVoiceLabRecording ? "Stop" : "Record")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundColor(state.isVoiceLabRecording ? Theme.windowBg : Theme.text0)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(state.isVoiceLabRecording ? Theme.coral : Theme.controlSurface, in: Capsule())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()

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

            Spacer(minLength: 4)

            Button {
                showRecordingsPopover.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Recordings (\(state.voiceLabTakes.count))")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundColor(Theme.text0)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Theme.controlSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .popover(isPresented: $showRecordingsPopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Recordings")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Button {
                            state.openRecordingsFolder()
                        } label: {
                            Image(systemName: "folder").font(.system(size: 11))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(state.voiceLabTakes) { take in
                                takeSidebarRow(take)
                            }
                        }
                    }
                    .frame(maxHeight: 320)
                }
                .padding(10)
                .frame(width: 240)
                .background(Theme.deckBg)
            }
        }
        .frame(height: 36)
    }

    // MARK: - Secondary Left Sidebar (R >= 644)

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
                    .focusEffectDisabled()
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
                    .focusEffectDisabled()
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
            .padding(.top, 12)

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

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(s.label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(isSelected ? Theme.text0 : Theme.text1)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if isCompare {
                    VoxMetadataPill("B", fontSize: 8.5)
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
                        if let mic = targetMic {
                            state.restoreDSPFromTake(take, toChannelID: mic.id)
                        }
                    }
                    .disabled(targetMic == nil)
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
                .focusEffectDisabled()
            }

            HStack(spacing: 5) {
                Text(Self.rowDateFormatter.string(from: s.createdAt))
                Text("·")
                Text(String(format: "%.1fs", s.durationSeconds))
            }
            .font(.system(size: 9.5, design: .monospaced))
            .foregroundColor(Theme.text2)

            HStack(spacing: 5) {
                VoxMetadataPill(s.dsp.activePresetName.replacingOccurrences(of: "SM7B ", with: ""), fontSize: 9)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(String(format: "%.1f LUFS", s.metrics.processed.integratedLufs))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(Theme.text2)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(isSelected ? Theme.raisedSurface : Theme.deckBg.opacity(0.45), in: shape)
        .overlay(
            shape.strokeBorder(
                isSelected ? Theme.accent.opacity(0.70) : Theme.hairline,
                lineWidth: isSelected ? 1.25 : 0.6
            )
        )
        .contentShape(shape)
        .onTapGesture {
            state.selectVoiceLabTake(take)
            showRecordingsPopover = false
        }
    }

    // MARK: - Right Detail Pane

    private func detailPane(showSidebar: Bool, detailWidth: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !showSidebar {
                    compactTopBar
                }

                if state.isVoiceLabRecording {
                    LiveRecordingWaveformView(telemetry: state.voiceLabTelemetry)
                } else if let take = selectedTake {
                    pinnedTransportBar(take)

                    if let msg = state.voiceLabStatusMessage {
                        Text(msg)
                            .font(Theme.mono10)
                            .foregroundColor(Theme.amber)
                    }

                    if detailWidth >= 960 {
                        let leftW = min(560, max(372, (detailWidth - 36) * 0.40))
                        let rightW = max(320, (detailWidth - 36) - leftW)
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 8) {
                                waveformSection(take)
                                presetActionRow(take)
                                metricsStrip(take)
                                if let b = compareTake {
                                    comparePanel(takeA: take, takeB: b)
                                }
                            }
                            .frame(width: leftW)

                            voiceLabPedalboard(boardWidth: rightW)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    } else {
                        waveformSection(take)
                        presetActionRow(take)
                        voiceLabPedalboard(boardWidth: detailWidth - 24)
                        metricsStrip(take)
                        if let b = compareTake {
                            comparePanel(takeA: take, takeB: b)
                        }
                    }
                } else {
                    emptyState
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func pinnedTransportBar(_ take: VoiceLabTake) -> some View {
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
            .frame(maxWidth: 224)
            .controlSize(.small)
            .focusEffectDisabled()

            Button {
                state.playOrSwitchVoiceLab(slot: activeSourceSlot)
            } label: {
                Image(systemName: state.voiceLabPlaying ? "stop.fill" : "play.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(state.voiceLabPlaying ? Theme.windowBg : Theme.text0)
                    .frame(width: 26, height: 26)
                    .background(state.voiceLabPlaying ? Theme.accent : Theme.controlSurface, in: Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .keyboardShortcut(.space, modifiers: [])
            .help("Play or stop selected take (Space)")

            Button {
                state.setVoiceLabLoop(!state.voiceLabLoopEnabled)
            } label: {
                Image(systemName: "repeat")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(state.voiceLabLoopEnabled ? Theme.accent : Theme.text2)
                    .frame(width: 26, height: 26)
                    .background(state.voiceLabLoopEnabled ? Theme.accent.opacity(0.16) : Theme.controlSurface, in: Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .keyboardShortcut("l", modifiers: [])
            .help("Toggle seamless looping (L)")

            Spacer(minLength: 4)

            Text(take.snapshot.label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(Theme.text1)
                .lineLimit(1)
            VoxMetadataPill(take.snapshot.dsp.activePresetName.replacingOccurrences(of: "SM7B ", with: ""), fontSize: 9)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .voxGlass(radius: 10)
    }

    private func waveformSection(_ take: VoiceLabTake) -> some View {
        let isAudition = (activeSourceSlot == .takeAAudition)
        let lowerBuckets = isAudition && !state.voiceLabAuditionWaveform.isEmpty
            ? state.voiceLabAuditionWaveform
            : state.voiceLabProcWaveform
        let lowerLabel = isAudition ? "AUDITION" : "PROCESSED"
        let lowerBadge = isAudition
            ? state.voiceLabAuditionPresetName
            : take.snapshot.dsp.activePresetName

        return VStack(spacing: 6) {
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
                height: 50,
                onSeek: { state.seekVoiceLab(toFraction: $0) }
            )

            ScrubbableWaveformLane(
                label: lowerLabel,
                accent: Theme.accent,
                buckets: lowerBuckets,
                badgeText: lowerBadge,
                telemetry: state.voiceLabTelemetry,
                isPlaying: state.voiceLabPlaying,
                loopEnabled: state.voiceLabLoopEnabled,
                loopStart: state.voiceLabLoopStart,
                loopEnd: state.voiceLabLoopEnd,
                height: 50,
                onSeek: { state.seekVoiceLab(toFraction: $0) }
            )
        }
    }

    private func presetActionRow(_ take: VoiceLabTake) -> some View {
        let presets = state.allPresets()
        let visibleCount = min(presets.count, 6)
        let overflowPresets = Array(presets.dropFirst(visibleCount))
        let applyLabel = targetMic.map { "Apply to \($0.name)" } ?? "No Mic Connected"

        return ViewThatFits(in: .horizontal) {
            // Single-row layout when room allows
            HStack(spacing: 6) {
                presetChips(presets: Array(presets.prefix(visibleCount)), overflow: overflowPresets)
                Spacer(minLength: 4)
                applyActions(label: applyLabel)
            }

            // Two-row layout on narrow panes (zero clipping!)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    presetChips(presets: Array(presets.prefix(4)), overflow: Array(presets.dropFirst(4)))
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    applyActions(label: applyLabel)
                }
            }
        }
    }

    @ViewBuilder
    private func presetChips(presets: [VoicePreset], overflow: [VoicePreset]) -> some View {
        ForEach(presets) { preset in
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
                    .foregroundColor(selected ? Theme.accent : Theme.text0)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(selected ? Theme.accent.opacity(0.14) : Theme.controlSurface, in: Capsule())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .fixedSize()
        }
        if !overflow.isEmpty {
            Button {
                showMorePresetsPopover.toggle()
            } label: {
                Text("More…")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(Theme.text1)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(Theme.controlSurface, in: Capsule())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .fixedSize()
            .popover(isPresented: $showMorePresetsPopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(overflow) { preset in
                        Button {
                            state.selectAuditionPreset(preset)
                            if state.voiceLabPlaybackSlot != .takeAAudition {
                                state.switchVoiceLabSlotLive(.takeAAudition)
                            }
                            showMorePresetsPopover = false
                        } label: {
                            Text(preset.name)
                                .font(.system(size: 11.5))
                                .foregroundColor(Theme.text0)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }
                .padding(8)
                .frame(minWidth: 180)
                .background(Theme.raisedSurface)
            }
        }
    }

    @ViewBuilder
    private func applyActions(label: String) -> some View {
        if state.canUndoLiveMicApply {
            Button("Undo") {
                state.undoApplyAuditionToLiveMic()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .focusEffectDisabled()
        }
        Button {
            state.applyAuditionToLiveMic(channelID: targetMic?.id)
        } label: {
            VoxPrimaryButtonLabel(label, isCapsule: true)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .fixedSize()
        .disabled(targetMic == nil)
        .opacity(targetMic == nil ? 0.5 : 1.0)
        .help(targetMic != nil ? "Apply audition DSP & Voice Isolation to \(targetMic!.name)" : "Add a hardware microphone channel to apply audition settings")
    }

    private func voiceLabPedalboard(boardWidth: CGFloat) -> some View {
        let isAuditionActive = (activeSourceSlot == .takeAAudition)
        return SignalChainPedalboardView(
            mode: .voiceLab,
            availableWidth: max(300, boardWidth),
            channelID: channel.id,
            meters: state.meters,
            voiceLabTelemetry: state.voiceLabTelemetry,
            dsp: Binding(
                get: { state.voiceLabAuditionDSP },
                set: { next in
                    state.updateAuditionDSP(next)
                    if state.voiceLabPlaybackSlot != .takeAAudition {
                        state.switchVoiceLabSlotLive(.takeAAudition)
                    }
                }
            ),
            voiceIsolationEnabled: Binding(
                get: { state.voiceLabAuditionANEEnabled },
                set: { en in
                    state.updateAuditionDSP(state.voiceLabAuditionDSP, voiceIsolationEnabled: en)
                    if state.voiceLabPlaybackSlot != .takeAAudition {
                        state.switchVoiceLabSlotLive(.takeAAudition)
                    }
                }
            ),
            voiceIsolationStrength: Binding(
                get: { state.voiceLabAuditionANEStrength },
                set: { st in
                    state.updateAuditionDSP(state.voiceLabAuditionDSP, voiceIsolationStrength: st)
                    if state.voiceLabPlaybackSlot != .takeAAudition {
                        state.switchVoiceLabSlotLive(.takeAAudition)
                    }
                }
            ),
            rackBypassed: .constant(false),
            fxSlots: [],
            expandedStage: $expandedStage,
            selectedEQBandIndex: $state.selectedEQBandIndex,
            voiceIsolationLatencyMs: 76.0,
            voiceIsolationSkippedOnMonitor: false,
            voiceLabANERendering: state.voiceLabAuditionANERendering,
            voiceLabANEUnavailable: state.voiceLabAuditionANEUnavailable,
            isVoiceLabAuditionActive: isAuditionActive,
            onCommitDSP: {
                state.updateAuditionDSP(state.voiceLabAuditionDSP)
                if state.voiceLabPlaybackSlot != .takeAAudition {
                    state.switchVoiceLabSlotLive(.takeAAudition)
                }
            },
            onToggleVoiceIsolation: nil
        )
    }

    private func metricsStrip(_ take: VoiceLabTake) -> some View {
        let raw = take.snapshot.metrics.raw
        let isAudition = (activeSourceSlot == .takeAAudition)
        let activeMetrics = (isAudition ? state.voiceLabAuditionMetrics : nil) ?? take.snapshot.metrics.processed
        return VStack(spacing: 4) {
            metricRow("Raw", m: raw, color: Theme.metadata)
            metricRow(isAudition ? "Audition" : "Processed", m: activeMetrics, color: Theme.metadata)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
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

    private func comparePanel(takeA: VoiceLabTake, takeB: VoiceLabTake) -> some View {
        let diffs = VoiceLabTakeSnapshot.diffDSP(from: takeA.snapshot, to: takeB.snapshot)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Compare")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.metadata)
                compareSlotButton("A Raw", slot: .takeARaw)
                compareSlotButton("A Proc", slot: .takeAProcessed)
                compareSlotButton("B Raw", slot: .takeBRaw)
                compareSlotButton("B Proc", slot: .takeBProcessed)
                Spacer()
                Button("Clear") { state.toggleCompareTake(takeB) }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Theme.text2)
            }
            if !diffs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(diffs) { d in
                            VoxMetadataPill(d.summary, fontSize: 9)
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(Theme.recessedTrack, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
    }

    private func compareSlotButton(_ title: String, slot: VoiceLabRecorder.PlaybackSlot) -> some View {
        let active = state.voiceLabPlaying && state.voiceLabPlaybackSlot == slot
        return Button(title) { state.playOrSwitchVoiceLab(slot: slot) }
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(active ? Theme.windowBg : Theme.text0)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(active ? Theme.accent : Theme.controlSurface, in: Capsule())
            .buttonStyle(.plain)
            .focusEffectDisabled()
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 28, weight: .medium))
                .foregroundColor(Theme.text2)
            Text("Record a take to start auditioning")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.text1)
            Text("Click Record — raw & processed WAVs stay saved here for instant A/B.")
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
