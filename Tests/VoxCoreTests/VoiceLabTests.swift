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

    func testWaveformEnvelopeLiveAuditionAnd96kHzCapacity() {
        let sr = 48000.0
        let frames = 24000 // 0.5s
        let rawL = (0..<frames).map { i -> Float in
            let t = Float(i) / Float(sr)
            return sinf(2 * .pi * 45 * t) * 0.4 + sinf(2 * .pi * 1000 * t) * 0.15
        }

        // 1. Waveform envelope
        let env = VoiceLabWaveform.buildEnvelope(left: rawL, right: rawL, buckets: 120)
        XCTAssertEqual(env.count, 120)
        XCTAssertTrue(env.allSatisfy { $0.max >= $0.min && $0.rms >= 0 })

        // 2. Offline audition renderer differs cleanly between Raw Bypass and Broadcast preset
        var bypassDSP = DSPSettingsModel()
        bypassDSP.bypassAll = true
        let rawAud = VoiceLabAuditionRenderer.renderAudition(rawL: rawL, rawR: rawL, sampleRate: sr, dsp: bypassDSP, buckets: 120)
        let bcastAud = VoiceLabAuditionRenderer.renderAudition(rawL: rawL, rawR: rawL, sampleRate: sr, dsp: SM7BPresets.all[0].dsp, buckets: 120)
        XCTAssertEqual(bcastAud.waveform.count, 120)
        XCTAssertLessThan(bcastAud.metrics.sub70HzPct, rawAud.metrics.sub70HzPct)

        // 3. Live real-time CVoxDSP audition engine + master mute gain=0 + seek + loop
        let rec = VoiceLabRecorder()
        rec.prepareAuditionEngine(sampleRate: sr, dsp: SM7BPresets.all[0].dsp)
        rec.loadPlaybackTakeA(rawL: rawL, rawR: rawL, procL: rawL, procR: rawL, sourceSampleRate: sr, playbackSampleRate: sr)
        rec.loopEnabled = true
        rec.setLoopRange(start: 0.2, end: 0.8)
        rec.startPlayback(slot: .takeAAudition)
        rec.seek(toFraction: 0.25)

        // Muted master gain = 0 produces silence
        var outL = [Float](repeating: 0, count: 512)
        var outR = [Float](repeating: 0, count: 512)
        outL.withUnsafeMutableBufferPointer { lPtr in
            outR.withUnsafeMutableBufferPointer { rPtr in
                rec.mixPlayback(left: lPtr.baseAddress!, right: rPtr.baseAddress!, frames: 512, gain: 0.0)
            }
        }
        XCTAssertEqual(outL.map { abs($0) }.max() ?? 0, 0.0, accuracy: 1e-6)

        // Audible master gain = 1.0 produces processed audio + click-free crossfade on preset switch
        rec.updateAuditionDSP(SM7BPresets.all[1].dsp, crossfade: true)
        outL = [Float](repeating: 0, count: 1024)
        outR = [Float](repeating: 0, count: 1024)
        outL.withUnsafeMutableBufferPointer { lPtr in
            outR.withUnsafeMutableBufferPointer { rPtr in
                rec.mixPlayback(left: lPtr.baseAddress!, right: rPtr.baseAddress!, frames: 1024, gain: 1.0)
            }
        }
        XCTAssertGreaterThan(outL.map { abs($0) }.max() ?? 0, 0.01)
        XCTAssertTrue(rec.isPlaying, "Looping audition must keep playing")

        // 4. 96 kHz recording capacity (10s must not cap at 7.5s)
        let sr96 = 96000.0
        rec.startRecording(durationSeconds: 10.0, sampleRate: sr96)
        let block = [Float](repeating: 0.1, count: 9600) // 0.1s @ 96kHz
        for _ in 0..<85 { // 8.5s > old 7.5s cap
            block.withUnsafeBufferPointer { ptr in
                rec.ingestAudio(rawL: ptr.baseAddress!, rawR: ptr.baseAddress!, procL: ptr.baseAddress!, procR: ptr.baseAddress!, frames: block.count, sampleRate: sr96)
            }
        }
        XCTAssertTrue(rec.isRecording, "96 kHz 10s take must still be recording at 8.5s")
        let wf = rec.liveRecordingWaveforms()
        XCTAssertEqual(wf.raw.count, VoiceLabRecorder.liveBucketCount)
        XCTAssertGreaterThan(wf.count, 800_000)
        _ = rec.stopRecording()
    }
}
