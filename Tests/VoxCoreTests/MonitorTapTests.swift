import XCTest
import CVoxDSP
@testable import VoxCoreCore

final class MonitorTapTests: XCTestCase {
    private func makeMicModel(tapMode: MonitorTapMode, voiceIsolation: Bool = true) -> ChannelModel {
        var mic = ChannelModel(
            id: "mic-test",
            name: "SM7B Test",
            kind: .hardwareInput(deviceUID: "fake", inputMode: .monoCh1),
            sfSymbol: "mic.fill",
            accentHex: "#38BDF8"
        )
        mic.dsp = DSPSettingsModel()
        mic.dsp.bypassAll = false
        mic.dsp.inputGainDb = 0
        mic.dsp.hpfEnabled = true
        mic.dsp.hpfFreqHz = 80
        mic.dsp.gateEnabled = false
        mic.dsp.eqEnabled = false
        mic.dsp.deesserEnabled = false
        mic.dsp.compEnabled = false
        mic.dsp.limiterEnabled = false
        mic.voiceIsolationEnabled = voiceIsolation
        mic.voiceIsolationStrength = 1.0
        mic.monitorTapMode = tapMode
        return mic
    }

    private func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumSq = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return sqrtf(sumSq / Float(samples.count))
    }

    func testBackwardsCompatibleConfigDecodeAndGainDbHelpers() throws {
        // Legacy JSON missing monitorTapMode, sampleRate, customPresets, preferences
        let legacyJSON = """
        {
          "channels": [
            {
              "id": "mic-1",
              "name": "SM7B Mic",
              "kind": { "hardwareInput": { "deviceUID": "scarlett", "inputMode": "Ch 1 (Mono → Center)" } },
              "sfSymbol": "mic.fill",
              "accentHex": "#38BDF8",
              "monitorVolume": 0.5,
              "streamVolume": 1.0,
              "micFXVolume": 1.0,
              "linkMonitorStream": false,
              "mutedMonitor": false,
              "mutedStream": false,
              "mutedMicFX": false,
              "solo": false,
              "voiceIsolationEnabled": false,
              "voiceIsolationStrength": 0.65,
              "dsp": {
                "bypassAll": false, "inputGainDb": 4.0, "phaseInvert": false,
                "hpfEnabled": true, "hpfFreqHz": 80.0,
                "gateEnabled": true, "gateThresholdDb": -44.0, "gateRatio": 3.5, "gateRangeDb": -24.0,
                "gateAttackMs": 3.0, "gateHoldMs": 120.0, "gateReleaseMs": 180.0,
                "eqEnabled": true, "eqBands": [],
                "deesserEnabled": true, "deesserFreqHz": 6800.0, "deesserThresholdDb": -26.0, "deesserMaxCutDb": 6.0,
                "compEnabled": true, "compThresholdDb": -18.0, "compRatio": 3.2, "compKneeDb": 6.0,
                "compAttackMs": 8.0, "compReleaseMs": 120.0, "compMakeupDb": 4.0,
                "limiterEnabled": true, "limiterCeilingDb": -1.0, "limiterReleaseMs": 80.0
              },
              "fxSlots": []
            },
            {
              "id": "app-1",
              "name": "Spotify",
              "kind": { "appTap": { "bundleID": "com.spotify.client", "appName": "Spotify" } },
              "sfSymbol": "music.note",
              "accentHex": "#34D399"
            }
          ],
          "monitorOutputUID": "arctis",
          "bufferFrames": 64,
          "monitorMasterVolume": 1.0,
          "streamMasterVolume": 1.0,
          "micFXMasterVolume": 1.0,
          "monitorMasterMuted": false,
          "streamMasterMuted": false,
          "micFXMasterMuted": false,
          "apiPort": 48955,
          "activePresetName": "SM7B Broadcast"
        }
        """
        let cfg = try JSONDecoder().decode(AppConfiguration.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(cfg.sampleRate, 48000)
        XCTAssertTrue(cfg.customPresets.isEmpty)
        XCTAssertFalse(cfg.preferences.launchAtLogin)
        XCTAssertTrue(cfg.preferences.autoCheckUpdates)
        XCTAssertEqual(cfg.channels[0].monitorTapMode, .dspOnly, "Legacy hardware mic defaults to dspOnly")
        XCTAssertEqual(cfg.channels[1].monitorTapMode, .full, "Legacy app tap defaults to full")

        // gainDb round-trip
        var mic = cfg.channels[0]
        mic.setGainDb(-6.0, for: .monitor)
        XCTAssertEqual(mic.gainDb(for: .monitor), -6.0, accuracy: 0.1)
        XCTAssertEqual(mic.streamVolume, 1.0, accuracy: 1e-5, "Monitor volume must be independent when unlinked")
        mic.setGainDb(-72.0, for: .monitor)
        XCTAssertEqual(mic.monitorVolume, 0.0, accuracy: 1e-6)
    }

    func testMonitorTapModesSkipHighLatencyANEWhileMicFXKeepsIt() async throws {
        // Load real Apple AUSoundIsolation (76.35ms latency)
        let isoInfo = PluginScanner.appleSoundIsolationPlugin()

        func runMode(_ mode: MonitorTapMode, inputFreq: Float) async throws -> (monRms: Float, mfxRms: Float, monFirstNonZero: Int, mfxFirstNonZero: Int) {
            let rt = ChannelRuntime(model: makeMicModel(tapMode: mode, voiceIsolation: true), sampleRate: 48000)
            let iso = HostedPluginInstance(slotID: "ane-iso", info: isoInfo, bypassed: false)
            let loaded = await iso.load(sampleRate: 48000, maxFrames: 1024)
            XCTAssertTrue(loaded)
            rt.setVoiceIsolationPlugin(iso)

            // Process 12 blocks of 256 frames (64ms < 76.35ms ANE latency!)
            // Raw / dspOnly / lowLatencyPlugins MUST deliver immediate signal on Monitor;
            // Full & MicFX MUST reflect ANE's ~76ms buffering delay / pure-noise suppression!
            var monOut: [Float] = []
            var mfxOut: [Float] = []
            var bufR = [Float](repeating: 0, count: 256)
            for blk in 0..<12 {
                var bufL = (0..<256).map { i -> Float in
                    let idx = blk * 256 + i
                    return sinf(2 * .pi * inputFreq * Float(idx) / 48000.0) * 0.4
                }
                bufR = bufL
                bufL.withUnsafeMutableBufferPointer { lPtr in
                    bufR.withUnsafeMutableBufferPointer { rPtr in
                        rt.processAndDistribute(left: lPtr.baseAddress!, right: rPtr.baseAddress!, frames: 256)
                    }
                }
                var outML = [Float](repeating: 0, count: 256)
                var outMR = [Float](repeating: 0, count: 256)
                var outFL = [Float](repeating: 0, count: 256)
                var outFR = [Float](repeating: 0, count: 256)
                _ = vox_ring_read(rt.ringMonitor, &outML, &outMR, 256)
                _ = vox_ring_read(rt.ringMicFX, &outFL, &outFR, 256)
                monOut.append(contentsOf: outML)
                mfxOut.append(contentsOf: outFL)
            }

            let monFirst = monOut.firstIndex { abs($0) > 1e-4 } ?? Int.max
            let mfxFirst = mfxOut.firstIndex { abs($0) > 1e-4 } ?? Int.max
            return (rms(Array(monOut.suffix(1024))), rms(Array(mfxOut.suffix(1024))), monFirst, mfxFirst)
        }

        // 1. raw: immediate, 40Hz NOT attenuated by 80Hz HPF
        let raw40 = try await runMode(.raw, inputFreq: 40)
        XCTAssertLessThan(raw40.monFirstNonZero, 10)
        XCTAssertGreaterThan(raw40.monRms, 0.25, "Raw tap must bypass HPF")

        // 2. dspOnly: immediate (skips 76ms ANE), 40Hz attenuated by 80Hz HPF, MicFX still delayed by ANE
        let dsp40 = try await runMode(.dspOnly, inputFreq: 40)
        XCTAssertLessThan(dsp40.monFirstNonZero, 10)
        XCTAssertLessThan(dsp40.monRms, raw40.monRms * 0.25, "dspOnly monitor tap must run 80Hz HPF")
        XCTAssertEqual(dsp40.mfxFirstNonZero, Int.max, "MicFX must still go through delayed ANE path")

        // 3. lowLatencyPlugins: auto-skips 76ms ANE (>5ms) on Monitor while MicFX keeps it
        let low1k = try await runMode(.lowLatencyPlugins, inputFreq: 1000)
        XCTAssertLessThan(low1k.monFirstNonZero, 10, "lowLatencyPlugins must skip 76ms AUSoundIsolation on Monitor")
        XCTAssertGreaterThan(low1k.monRms, 0.20)
        XCTAssertEqual(low1k.mfxFirstNonZero, Int.max, "MicFX must keep AUSoundIsolation")

        // 4. full: Monitor matches MicFX (delayed by ANE)
        let full1k = try await runMode(.full, inputFreq: 1000)
        XCTAssertEqual(full1k.monFirstNonZero, full1k.mfxFirstNonZero)
    }

    func testVoiceIsolationSkippedOnMonitorBreakdownFlag() {
        let engine = VoxAudioEngine()

        for mode in [MonitorTapMode.raw, .dspOnly, .lowLatencyPlugins] {
            let mic = makeMicModel(tapMode: mode, voiceIsolation: true)
            let b = engine.latencyBreakdown(forChannel: mic.id, channelModel: mic, bufferFramesOverride: 64)
            XCTAssertTrue(b.isVoiceIsolationSkippedOnMonitor, "Expected ANE skipped on Monitor in \(mode.rawValue) mode")
            XCTAssertEqual(Int((b.voiceIsolationLatencyMs ?? 0).rounded()), 76)
        }

        let fullMic = makeMicModel(tapMode: .full, voiceIsolation: true)
        let fullB = engine.latencyBreakdown(forChannel: fullMic.id, channelModel: fullMic, bufferFramesOverride: 64)
        XCTAssertFalse(fullB.isVoiceIsolationSkippedOnMonitor, "Expected ANE active on Monitor in full mode")

        let offMic = makeMicModel(tapMode: .dspOnly, voiceIsolation: false)
        let offB = engine.latencyBreakdown(forChannel: offMic.id, channelModel: offMic, bufferFramesOverride: 64)
        XCTAssertFalse(offB.isVoiceIsolationSkippedOnMonitor)
        XCTAssertNil(offB.voiceIsolationLatencyMs)
    }
}
