import XCTest
@testable import VoxCoreCore

final class VoiceLabTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("voxcore-voicelab-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testWAV24BitStereoRoundTrip() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sr = 48000.0
        let count = 4800
        let left = (0..<count).map { sinf(2 * .pi * 440 * Float($0) / Float(sr)) * 0.65 }
        let right = (0..<count).map { cosf(2 * .pi * 880 * Float($0) / Float(sr)) * 0.35 }
        let url = dir.appendingPathComponent("test.wav")

        try WAVCodec.write24BitStereoWAV(left: left, right: right, sampleRate: sr, to: url)
        let decoded = try WAVCodec.readWAV(from: url)

        XCTAssertEqual(decoded.sampleRate, sr, accuracy: 0.1)
        XCTAssertEqual(decoded.channels, 2)
        XCTAssertEqual(decoded.frameCount, count)
        for i in stride(from: 0, to: count, by: 37) {
            XCTAssertEqual(decoded.left[i], left[i], accuracy: 1e-4)
            XCTAssertEqual(decoded.right[i], right[i], accuracy: 1e-4)
        }
    }

    func testAnalyzerMetricsOnToneAndRumble() {
        let sr = 48000.0
        let frames = 48000 // 1 second
        // Raw: 40Hz rumble + quieter 1kHz speech tone
        let rawL = (0..<frames).map { i -> Float in
            let t = Float(i) / Float(sr)
            return sinf(2 * .pi * 40 * t) * 0.35 + sinf(2 * .pi * 1000 * t) * 0.15
        }
        // Processed: clean 1kHz tone
        let procL = (0..<frames).map { i -> Float in
            let t = Float(i) / Float(sr)
            return sinf(2 * .pi * 1000 * t) * 0.35
        }

        let metrics = VoiceLabAnalyzer.analyze(rawL: rawL, rawR: rawL, procL: procL, procR: procL, sampleRate: sr)
        XCTAssertGreaterThan(metrics.raw.sub70HzPct, 50.0)
        XCTAssertLessThan(metrics.processed.sub70HzPct, 2.0)
        XCTAssertGreaterThanOrEqual(metrics.processed.truePeakDbTP, metrics.processed.peakDb - 0.05)
        XCTAssertGreaterThan(metrics.processed.integratedLufs, -20.0)
        XCTAssertLessThan(metrics.processed.integratedLufs, -5.0)
        XCTAssertGreaterThan(metrics.processed.momentaryLufsMax, -20.0)
        XCTAssertFalse(metrics.hardwareVerdict.isEmpty)
    }

    func testStoreSaveReloadEditSelfHealingIndexAndDelete() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VoiceLabStore(directory: dir)
        let frames = 24000
        let tone = (0..<frames).map { sinf(2 * .pi * 440 * Float($0) / 48000) * 0.25 }
        let metrics = VoiceLabAnalyzer.analyze(rawL: tone, rawR: tone, procL: tone, procR: tone, sampleRate: 48000)
        let audio = VoiceLabCapturedAudio(rawL: tone, rawR: tone, procL: tone, procR: tone, sampleRate: 48000, metrics: metrics)

        let hw = VoiceLabHardwareSnapshot(
            channelId: "mic-1",
            channelName: "SM7B Mic",
            inputDeviceUID: "scarlett-uid",
            inputDeviceName: "Scarlett 4i4 USB",
            inputMode: HardwareInputMode.monoCh1.rawValue,
            inputGainDb: 5.0,
            monitorOutputUID: "arctis-uid",
            monitorOutputName: "Arctis Nova Pro",
            routing: VoiceLabRoutingSnapshot(
                monitorVolume: 0, streamVolume: 1, micFXVolume: 1,
                mutedMonitor: true, mutedStream: false, mutedMicFX: false, driverLoaded: true
            )
        )
        let dspSnap = VoiceLabDSPSnapshot(
            activePresetName: "SM7B Broadcast",
            bypassAll: false,
            voiceIsolationEnabled: true,
            voiceIsolationStrength: 0.65,
            settings: SM7BPresets.all[0].dsp
        )
        let plugin = VoiceLabPluginSnapshot(
            slotId: "ane-iso",
            format: "AU",
            name: "AUSoundIsolation (Neural Engine)",
            vendor: "Apple",
            componentId: "au:aufx:vois:appl",
            bypassed: false,
            parameters: ["Wet/Dry Mix": 65.0],
            stateBase64: "AAAA"
        )

        let saved = try store.saveTake(
            audio: audio, hardware: hw, dsp: dspSnap, plugins: [plugin],
            bufferFrames: 64, label: "Morning Check", notes: "Close proximity"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.rawWavURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.processedWavURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.snapshotURL.path))

        // Delete index.json and verify loadAllTakes() rebuilds it cleanly
        let indexURL = dir.appendingPathComponent("index.json")
        try FileManager.default.removeItem(at: indexURL)
        let reloaded = store.loadAllTakes()
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: indexURL.path))
        XCTAssertEqual(reloaded[0].snapshot.label, "Morning Check")
        XCTAssertEqual(reloaded[0].snapshot.plugins.first?.parameters["Wet/Dry Mix"], 65.0)

        // Update metadata
        let edited = try store.updateTakeMetadata(id: saved.id, label: "Renamed", notes: "dbx off")
        XCTAssertEqual(edited?.snapshot.label, "Renamed")
        XCTAssertEqual(store.readIndexEntries().first?.label, "Renamed")

        // Path traversal rejected
        XCTAssertNil(store.loadTake(id: "../etc"))

        // Diff detection
        var modified = saved.snapshot
        var settingsB = modified.dsp.settings
        settingsB.hpfFreqHz = 95
        settingsB.compThresholdDb = -22
        modified = VoiceLabTakeSnapshot(
            id: "b", createdAt: Date(), label: "B", notes: "",
            durationSeconds: 0.5, sampleRate: 48000, channels: 2, frameCount: frames, bufferFrames: 64,
            appVersion: "1.1.0", gitCommit: "abc", hardware: hw,
            dsp: VoiceLabDSPSnapshot(activePresetName: "Custom", bypassAll: false, voiceIsolationEnabled: true, voiceIsolationStrength: 0.8, settings: settingsB),
            plugins: [plugin], metrics: metrics
        )
        let diffs = VoiceLabTakeSnapshot.diffDSP(from: saved.snapshot, to: modified)
        XCTAssertTrue(diffs.contains { $0.id == "hpf-f" })
        XCTAssertTrue(diffs.contains { $0.id == "cmp-th" })
        XCTAssertTrue(diffs.contains { $0.id == "preset" })

        // Delete
        try store.deleteTake(id: saved.id)
        XCTAssertTrue(store.loadAllTakes().isEmpty)
        XCTAssertTrue(store.readIndexEntries().isEmpty)
    }
}
