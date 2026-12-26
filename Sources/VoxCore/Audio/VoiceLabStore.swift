import Foundation

public final class VoiceLabStore {
    public let directory: URL
    private let fm = FileManager.default
    private let indexURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL = VoxCoreStorage.recordingsDirectory()) {
        self.directory = directory
        self.indexURL = directory.appendingPathComponent("index.json")

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func ensureDirectory() throws {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public static func makeTakeID(date: Date = Date(), shortSuffix: String = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6)).lowercased()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "\(formatter.string(from: date))_\(shortSuffix)"
    }

    @discardableResult
    public func saveTake(
        audio: VoiceLabCapturedAudio,
        hardware: VoiceLabHardwareSnapshot,
        dsp: VoiceLabDSPSnapshot,
        plugins: [VoiceLabPluginSnapshot],
        bufferFrames: UInt32,
        label: String? = nil,
        notes: String = "",
        appVersion: String = VoxCoreStorage.appVersion,
        gitCommit: String = VoxCoreStorage.gitCommit,
        date: Date = Date()
    ) throws -> VoiceLabTake {
        try ensureDirectory()
        let takeID = Self.makeTakeID(date: date)
        let folderURL = directory.appendingPathComponent(takeID, isDirectory: true)
        try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let rawURL = folderURL.appendingPathComponent("raw.wav")
        let procURL = folderURL.appendingPathComponent("processed.wav")
        try WAVCodec.write24BitStereoWAV(left: audio.rawL, right: audio.rawR, sampleRate: audio.sampleRate, to: rawURL)
        try WAVCodec.write24BitStereoWAV(left: audio.procL, right: audio.procR, sampleRate: audio.sampleRate, to: procURL)

        let defaultLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? label!.trimmingCharacters(in: .whitespacesAndNewlines)
            : dsp.activePresetName

        let snapshot = VoiceLabTakeSnapshot(
            schemaVersion: 1,
            id: takeID,
            createdAt: date,
            label: defaultLabel,
            notes: notes,
            durationSeconds: audio.durationSeconds,
            sampleRate: audio.sampleRate,
            channels: 2,
            frameCount: audio.frameCount,
            bufferFrames: bufferFrames,
            appVersion: appVersion,
            gitCommit: gitCommit,
            files: VoiceLabFilesManifest(rawWav: "raw.wav", processedWav: "processed.wav"),
            hardware: hardware,
            dsp: dsp,
            plugins: plugins,
            metrics: audio.metrics
        )

        let snapURL = folderURL.appendingPathComponent("snapshot.json")
        let data = try encoder.encode(snapshot)
        try data.write(to: snapURL, options: .atomic)

        let take = VoiceLabTake(snapshot: snapshot, folderURL: folderURL)
        _ = rebuildIndex(from: loadAllTakesWithoutRebuild())
        return take
    }

    public func loadAllTakes() -> [VoiceLabTake] {
        let takes = loadAllTakesWithoutRebuild()
        let expected = takes.map { VoiceLabTakeIndexEntry(from: $0.snapshot, folderName: $0.folderURL.lastPathComponent) }
        if !indexMatches(expected) {
            _ = rebuildIndex(from: takes)
        }
        return takes
    }

    public func loadTake(id: String) -> VoiceLabTake? {
        guard isValidTakeID(id) else { return nil }
        let folderURL = directory.appendingPathComponent(id, isDirectory: true)
        return loadTake(at: folderURL)
    }

    @discardableResult
    public func updateTakeMetadata(id: String, label: String, notes: String) throws -> VoiceLabTake? {
        guard var take = loadTake(id: id) else { return nil }
        take.snapshot.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        take.snapshot.notes = notes
        let data = try encoder.encode(take.snapshot)
        try data.write(to: take.snapshotURL, options: .atomic)
        _ = rebuildIndex(from: loadAllTakesWithoutRebuild())
        return take
    }

    public func deleteTake(id: String) throws {
        guard isValidTakeID(id) else { return }
        let folderURL = directory.appendingPathComponent(id, isDirectory: true)
        if fm.fileExists(atPath: folderURL.path) {
            try fm.removeItem(at: folderURL)
        }
        _ = rebuildIndex(from: loadAllTakesWithoutRebuild())
    }

    @discardableResult
    public func enforceRetention(maxTakes: Int) -> Int {
        guard maxTakes > 0 else { return 0 }
        let takes = loadAllTakesWithoutRebuild()
        guard takes.count > maxTakes else { return 0 }
        var removed = 0
        for take in takes.dropFirst(maxTakes) {
            if fm.fileExists(atPath: take.folderURL.path) {
                try? fm.removeItem(at: take.folderURL)
                removed += 1
            }
        }
        if removed > 0 {
            _ = rebuildIndex(from: loadAllTakesWithoutRebuild())
        }
        return removed
    }

    public func loadAudio(for take: VoiceLabTake) throws -> (raw: WAVAudioData, processed: WAVAudioData) {
        let raw = try WAVCodec.readWAV(from: take.rawWavURL)
        let proc = try WAVCodec.readWAV(from: take.processedWavURL)
        return (raw, proc)
    }

    public func readIndexEntries() -> [VoiceLabTakeIndexEntry] {
        guard let data = try? Data(contentsOf: indexURL),
              let entries = try? decoder.decode([VoiceLabTakeIndexEntry].self, from: data) else {
            return []
        }
        return entries
    }

    private func isValidTakeID(_ id: String) -> Bool {
        !id.isEmpty && !id.contains("/") && !id.contains("\\") && !id.contains("..")
    }

    private func loadAllTakesWithoutRebuild() -> [VoiceLabTake] {
        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var takes: [VoiceLabTake] = []
        for url in items {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            if let take = loadTake(at: url) {
                takes.append(take)
            }
        }
        return takes.sorted { $0.snapshot.createdAt > $1.snapshot.createdAt }
    }

    private func loadTake(at folderURL: URL) -> VoiceLabTake? {
        let snapURL = folderURL.appendingPathComponent("snapshot.json")
        guard let data = try? Data(contentsOf: snapURL),
              let snap = try? decoder.decode(VoiceLabTakeSnapshot.self, from: data) else {
            return nil
        }
        let rawURL = folderURL.appendingPathComponent(snap.files.rawWav)
        let procURL = folderURL.appendingPathComponent(snap.files.processedWav)
        guard fm.fileExists(atPath: rawURL.path), fm.fileExists(atPath: procURL.path) else {
            return nil
        }
        return VoiceLabTake(snapshot: snap, folderURL: folderURL)
    }

    private func indexMatches(_ expected: [VoiceLabTakeIndexEntry]) -> Bool {
        guard fm.fileExists(atPath: indexURL.path) else { return expected.isEmpty }
        return readIndexEntries() == expected
    }

    @discardableResult
    private func rebuildIndex(from takes: [VoiceLabTake]) -> [VoiceLabTakeIndexEntry] {
        let entries = takes.map { VoiceLabTakeIndexEntry(from: $0.snapshot, folderName: $0.folderURL.lastPathComponent) }
        if fm.fileExists(atPath: directory.path), let data = try? encoder.encode(entries) {
            try? data.write(to: indexURL, options: .atomic)
        }
        return entries
    }
}
