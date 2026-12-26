import SwiftUI

public struct VoiceLabHistoryView: View {
    @ObservedObject var state: AppState
    let channel: ChannelModel

    @State private var copiedTakeID: String? = nil
    @State private var editingLabel: String = ""
    @State private var editingNotes: String = ""
    @State private var editingTakeID: String? = nil

    private var selectedTake: VoiceLabTake? {
        guard let id = state.selectedTakeID else { return state.voiceLabTakes.first }
        return state.voiceLabTakes.first { $0.id == id }
    }

    private var compareTake: VoiceLabTake? {
        guard let id = state.compareTakeID, id != selectedTake?.id else { return nil }
        return state.voiceLabTakes.first { $0.id == id }
    }

    private static let rowDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()

    public init(state: AppState, channel: ChannelModel) {
        self.state = state
        self.channel = channel
    }

    public var body: some View {
        ModuleCard(
            title: "VOICE LAB & TAKE HISTORY",
            accent: Theme.emerald,
            badge: state.isVoiceLabRecording ? "REC" : "\(state.voiceLabTakes.count) SAVED"
        ) {
            VStack(alignment: .leading, spacing: 8) {
                recordBar

                if state.isVoiceLabRecording {
                    ProgressView(value: state.voiceLabProgress)
                        .tint(Theme.coral)
                }

                if let msg = state.voiceLabStatusMessage {
                    Text(msg)
                        .font(Theme.mono10)
                        .foregroundColor(Theme.amber)
                }

                if let active = selectedTake {
                    activeTakePanel(active)
                } else {
                    Text("No saved takes yet — record a check to persist raw.wav, processed.wav, and snapshot.json.")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.text2)
                }

                if let a = selectedTake, let b = compareTake {
                    comparePanel(takeA: a, takeB: b)
                }

                if !state.voiceLabTakes.isEmpty {
                    Divider()
                    historyList
                }
            }
        }
        .onAppear { syncEditorFields() }
        .onChange(of: state.selectedTakeID) { _, _ in syncEditorFields() }
    }

    private var recordBar: some View {
        HStack(spacing: 8) {
            Button(action: { state.toggleVoiceLabRecord() }) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(state.isVoiceLabRecording ? Theme.coral : Theme.emerald)
                        .frame(width: 7, height: 7)
                    Text(state.isVoiceLabRecording ? "Stop & Save" : "Record Check")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(state.isVoiceLabRecording ? Theme.coral : Theme.emerald)
            .controlSize(.small)

            Picker("", selection: $state.voiceLabDurationSeconds) {
                Text("5s").tag(5.0)
                Text("10s").tag(10.0)
                Text("15s").tag(15.0)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 118)
            .disabled(state.isVoiceLabRecording)

            Spacer()

            Button(action: { state.openRecordingsFolder() }) {
                Label("Folder", systemImage: "folder")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help(state.voiceLabStore.directory.path)
        }
    }

    private func activeTakePanel(_ take: VoiceLabTake) -> some View {
        let s = take.snapshot
        let raw = s.metrics.raw
        let proc = s.metrics.processed
        let isPlayingA = state.voiceLabPlaying && (state.voiceLabPlaybackSlot == .takeARaw || state.voiceLabPlaybackSlot == .takeAProcessed)
        let playingRawA = state.voiceLabPlaying && state.voiceLabPlaybackSlot == .takeARaw
        let playingProcA = state.voiceLabPlaying && state.voiceLabPlaybackSlot == .takeAProcessed

        return VStack(alignment: .leading, spacing: 6) {
            // Transport & Quick Actions
            HStack(spacing: 6) {
                Button(playingRawA ? "■ Raw" : "▶ Raw") {
                    state.playOrSwitchVoiceLab(slot: .takeARaw)
                }
                .buttonStyle(.bordered)
                .tint(playingRawA ? Theme.amber : Theme.text1)
                .controlSize(.small)

                Button(playingProcA ? "■ Proc" : "▶ Proc") {
                    state.playOrSwitchVoiceLab(slot: .takeAProcessed)
                }
                .buttonStyle(.borderedProminent)
                .tint(playingProcA ? Theme.emerald : Theme.cyan)
                .controlSize(.small)

                if isPlayingA {
                    Text(String(format: "%.0f%%", state.voiceLabPlaybackProgress * 100))
                        .font(Theme.mono10)
                        .foregroundColor(Theme.cyan)
                        .monospacedDigit()
                }

                Spacer()

                Button("Restore DSP") {
                    state.restoreDSPFromTake(take, toChannelID: channel.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button(action: { state.revealTakeInFinder(take) }) {
                    Image(systemName: "magnifyingglass.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Reveal take folder in Finder")

                Button(action: {
                    state.copyTakePath(take)
                    copiedTakeID = take.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if copiedTakeID == take.id { copiedTakeID = nil }
                    }
                }) {
                    HStack(spacing: 3) {
                        Image(systemName: copiedTakeID == take.id ? "checkmark" : "doc.on.doc")
                        Text(copiedTakeID == take.id ? "Copied" : "Path")
                    }
                    .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .tint(copiedTakeID == take.id ? Theme.emerald : nil)
                .controlSize(.mini)
                .help("Copy folder path for Astra / agents")
            }

            // Label & Notes inline editing
            HStack(spacing: 6) {
                TextField("Label", text: $editingLabel, onCommit: { commitMetadata(for: take) })
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10, weight: .semibold))
                    .frame(maxWidth: 180)
                TextField("Notes (mic distance, gain, room...)", text: $editingNotes, onCommit: { commitMetadata(for: take) })
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10))
                Button("Save") { commitMetadata(for: take) }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }

            // Metrics Raw vs Processed
            HStack(spacing: 12) {
                statCol("RAW INPUT", m: raw, color: Theme.text1)
                Divider().frame(height: 46)
                statCol("VOXCORE OUT", m: proc, color: Theme.emerald)
            }
            .padding(7)
            .background(Theme.bg1)
            .cornerRadius(6)

            Text(s.metrics.hardwareVerdict)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(Theme.cyan)
        }
    }

    private func comparePanel(takeA: VoiceLabTake, takeB: VoiceLabTake) -> some View {
        let diffs = VoiceLabTakeSnapshot.diffDSP(from: takeA.snapshot, to: takeB.snapshot)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("COMPARE A vs B")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(Theme.violet)
                Spacer()
                Button("Clear") { state.toggleCompareTake(takeB) }
                    .buttonStyle(.plain)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Theme.text2)
            }

            HStack(spacing: 5) {
                compareSlotButton("A Raw", slot: .takeARaw, accent: Theme.text1)
                compareSlotButton("A Proc", slot: .takeAProcessed, accent: Theme.cyan)
                compareSlotButton("B Raw", slot: .takeBRaw, accent: Theme.amber)
                compareSlotButton("B Proc", slot: .takeBProcessed, accent: Theme.violet)
            }

            HStack(spacing: 12) {
                compareMetricCol("A: \(takeA.snapshot.label)", m: takeA.snapshot.metrics.processed, color: Theme.cyan)
                Divider().frame(height: 30)
                compareMetricCol("B: \(takeB.snapshot.label)", m: takeB.snapshot.metrics.processed, color: Theme.violet)
            }

            if !diffs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(diffs) { d in
                            Text(d.summary)
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundColor(Theme.amber)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Theme.amber.opacity(0.12))
                                .cornerRadius(4)
                        }
                    }
                }
            } else {
                Text("Identical DSP settings")
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text2)
            }
        }
        .padding(7)
        .background(Theme.bg0)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.violet.opacity(0.45), lineWidth: 1))
        .cornerRadius(6)
    }

    private func compareSlotButton(_ title: String, slot: VoiceLabRecorder.PlaybackSlot, accent: Color) -> some View {
        let active = state.voiceLabPlaying && state.voiceLabPlaybackSlot == slot
        return Button(active ? "■ \(title)" : "▶ \(title)") {
            state.playOrSwitchVoiceLab(slot: slot)
        }
        .font(.system(size: 10, weight: .semibold, design: .monospaced))
        .foregroundColor(active ? Theme.bg0 : accent)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 3)
        .background(active ? accent : Theme.bg2)
        .cornerRadius(5)
        .buttonStyle(.plain)
    }

    private var historyList: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(state.voiceLabTakes) { take in
                    let isSelected = (selectedTake?.id == take.id)
                    let isCompare = (state.compareTakeID == take.id)
                    let s = take.snapshot
                    let dSnr = s.metrics.processed.snrDb - s.metrics.raw.snrDb

                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(Self.rowDateFormatter.string(from: s.createdAt))
                                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                                    .foregroundColor(Theme.text2)
                                Text(s.label)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(Theme.text0)
                                    .lineLimit(1)
                                Text(s.dsp.activePresetName)
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .foregroundColor(Theme.cyan)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Theme.cyan.opacity(0.12))
                                    .cornerRadius(3)
                                    .lineLimit(1)
                            }
                            Text(String(
                                format: "%.1fs · LUFS %.1f→%.1f · SNR %+.0fdB · <70Hz %.1f%%→%.1f%%",
                                s.durationSeconds,
                                s.metrics.raw.integratedLufs, s.metrics.processed.integratedLufs,
                                dSnr,
                                s.metrics.raw.sub70HzPct, s.metrics.processed.sub70HzPct
                            ))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(Theme.text1)
                            .monospacedDigit()
                            .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        Button(isCompare ? "B ✓" : "CMP") {
                            state.toggleCompareTake(take)
                        }
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundColor(isCompare ? Theme.bg0 : Theme.violet)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(isCompare ? Theme.violet : Theme.violet.opacity(0.14))
                        .cornerRadius(4)
                        .buttonStyle(.plain)
                        .disabled(isSelected)

                        Button(action: { state.restoreDSPFromTake(take, toChannelID: channel.id) }) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(Theme.cyan)
                        .help("Restore DSP settings from take")

                        Button(action: { state.revealTakeInFinder(take) }) {
                            Image(systemName: "folder")
                                .font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(Theme.text1)
                        .help("Reveal in Finder")

                        Button(action: { state.copyTakePath(take) }) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(Theme.text1)
                        .help("Copy folder path")

                        Button(action: { state.deleteVoiceLabTake(id: take.id) }) {
                            Image(systemName: "trash")
                                .font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(Theme.coral)
                        .help("Delete take")
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(isSelected ? Theme.bg3 : Theme.bg1)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(isSelected ? Theme.emerald.opacity(0.7) : (isCompare ? Theme.violet.opacity(0.6) : Theme.hairline), lineWidth: 1)
                    )
                    .cornerRadius(5)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        state.selectVoiceLabTake(take)
                    }
                }
            }
        }
        .frame(maxHeight: 220)
    }

    private func statCol(_ title: String, m: VoiceLabChannelMetrics, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(color)
            Text(String(format: "Pk %.1f  TP %.1f dBTP  RMS %.1f", m.peakDb, m.truePeakDbTP, m.rmsDb))
                .font(Theme.mono10)
                .foregroundColor(Theme.text0)
            Text(String(format: "LUFS %.1f  Floor %.1f  SNR %.0f dB  <70Hz %.1f%%", m.integratedLufs, m.noiseFloorDb, m.snrDb, m.sub70HzPct))
                .font(Theme.mono10)
                .foregroundColor(Theme.text1)
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func compareMetricCol(_ title: String, m: VoiceLabChannelMetrics, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(color)
                .lineLimit(1)
            Text(String(format: "TP %.1f · LUFS %.1f · SNR %.0f · <70Hz %.1f%%", m.truePeakDbTP, m.integratedLufs, m.snrDb, m.sub70HzPct))
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(Theme.text0)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func syncEditorFields() {
        guard let t = selectedTake else {
            editingTakeID = nil
            editingLabel = ""
            editingNotes = ""
            return
        }
        editingTakeID = t.id
        editingLabel = t.snapshot.label
        editingNotes = t.snapshot.notes
    }

    private func commitMetadata(for take: VoiceLabTake) {
        guard editingTakeID == take.id else { return }
        state.updateVoiceLabTakeMetadata(id: take.id, label: editingLabel, notes: editingNotes)
    }
}
