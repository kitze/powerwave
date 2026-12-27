import XCTest
import AppKit
@testable import VoxCoreCore

final class PersistenceAndConfigTests: XCTestCase {
    func testAppConfigurationRoundTripWithPluginState() throws {
        var mic = ChannelModel(
            id: "mic-1",
            name: "SM7B Mic",
            kind: .hardwareInput(deviceUID: "scarlett", inputMode: .monoCh1),
            sfSymbol: "mic.fill",
            accentHex: "#38BDF8"
        )
        mic.dsp = SM7BPresets.all[0].dsp
        mic.voiceIsolationEnabled = true
        mic.voiceIsolationStrength = 0.72
        mic.fxSlots = [
            FXSlotModel(
                id: "slot-1",
                plugin: PluginScanner.appleSoundIsolationPlugin(),
                bypassed: false,
                stateBase64: "dGVzdC1zdGF0ZQ=="
            )
        ]

        let cfg = AppConfiguration(
            channels: [mic],
            monitorOutputUID: "arctis",
            bufferFrames: 64,
            monitorMasterVolume: 1.0,
            streamMasterVolume: 0.9,
            micFXMasterVolume: 1.0,
            monitorMasterMuted: false,
            streamMasterMuted: false,
            micFXMasterMuted: false,
            apiPort: 48955,
            activePresetName: SM7BPresets.all[0].name
        )

        let data = try JSONEncoder().encode(cfg)
        let decoded = try JSONDecoder().decode(AppConfiguration.self, from: data)
        XCTAssertEqual(decoded.bufferFrames, 64)
        XCTAssertEqual(decoded.channels.count, 1)
        XCTAssertEqual(decoded.channels[0].fxSlots.first?.stateBase64, "dGVzdC1zdGF0ZQ==")
        XCTAssertEqual(decoded.channels[0].voiceIsolationStrength, 0.72, accuracy: 0.001)
    }

    func testDevAndStableStorageSeparationAndImport() throws {
        let stableDir = VoxCoreStorage.appSupportDirectory(bundleIdentifier: "io.kitze.powerwave", envOverride: nil)
        let devDir = VoxCoreStorage.appSupportDirectory(bundleIdentifier: "io.kitze.powerwave.dev", envOverride: nil)
        XCTAssertEqual(stableDir.lastPathComponent, "PowerWave")
        XCTAssertEqual(devDir.lastPathComponent, "PowerWave Dev")

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("voxcore-storage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let src = tmp.appendingPathComponent("stable.json")
        let dst = tmp.appendingPathComponent("dev/config.json")
        let cfg = AppConfiguration(
            channels: [],
            monitorOutputUID: "out",
            bufferFrames: 128,
            monitorMasterVolume: 1, streamMasterVolume: 1, micFXMasterVolume: 1,
            monitorMasterMuted: false, streamMasterMuted: false, micFXMasterMuted: false,
            apiPort: 48955, activePresetName: "SM7B Broadcast"
        )
        try JSONEncoder().encode(cfg).write(to: src)

        let imported = try VoxCoreStorage.importStableConfigToDev(sourceConfigURL: src, destConfigURL: dst)
        XCTAssertTrue(imported)
        let devCfg = try JSONDecoder().decode(AppConfiguration.self, from: Data(contentsOf: dst))
        XCTAssertEqual(devCfg.apiPort, 48956, "Imported Dev config must switch control port from 48955 to 48956")
    }

    func testDriverVersionStatusDetection() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("voxcore-driver-status-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        func makeFakeDriver(name: String, shortVer: String, buildVer: String) throws -> String {
            let contents = tmp.appendingPathComponent("\(name)/Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "CFBundleShortVersionString": shortVer,
                "CFBundleVersion": buildVer
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            return tmp.appendingPathComponent(name).path
        }

        let v1 = try makeFakeDriver(name: "installed.driver", shortVer: "1.0.0", buildVer: "1")
        let v1Same = try makeFakeDriver(name: "bundled-same.driver", shortVer: "1.0.0", buildVer: "1")
        let v2 = try makeFakeDriver(name: "bundled-new.driver", shortVer: "1.1.0", buildVer: "1.1.0")

        XCTAssertEqual(
            DriverInstaller.driverStatus(installedPath: tmp.appendingPathComponent("missing.driver").path, bundledPath: v2, isLoaded: false),
            .notInstalled(bundled: DriverBundleVersion(shortVersion: "1.1.0", buildVersion: "1.1.0"))
        )
        XCTAssertEqual(
            DriverInstaller.driverStatus(installedPath: v1, bundledPath: v2, isLoaded: true),
            .updateAvailable(
                installed: DriverBundleVersion(shortVersion: "1.0.0", buildVersion: "1"),
                bundled: DriverBundleVersion(shortVersion: "1.1.0", buildVersion: "1.1.0")
            )
        )
        XCTAssertEqual(
            DriverInstaller.driverStatus(installedPath: v1, bundledPath: v1Same, isLoaded: false),
            .installedNotLoaded(version: DriverBundleVersion(shortVersion: "1.0.0", buildVersion: "1"))
        )
        XCTAssertEqual(
            DriverInstaller.driverStatus(installedPath: v1, bundledPath: v1Same, isLoaded: true),
            .upToDate(version: DriverBundleVersion(shortVersion: "1.0.0", buildVersion: "1"))
        )

        XCTAssertTrue(DriverStatus.notInstalled(bundled: nil).needsAttention)
        XCTAssertTrue(
            DriverStatus.updateAvailable(
                installed: DriverBundleVersion(shortVersion: "1.0.0", buildVersion: "1"),
                bundled: DriverBundleVersion(shortVersion: "1.4.0", buildVersion: "1.4.0")
            ).needsAttention
        )
        XCTAssertTrue(DriverStatus.installedNotLoaded(version: DriverBundleVersion(shortVersion: "1.0.0", buildVersion: "1")).needsAttention)
        XCTAssertFalse(DriverStatus.upToDate(version: DriverBundleVersion(shortVersion: "1.4.0", buildVersion: "1.4.0")).needsAttention)
    }

    func testRelativeDeltaLinkAndUnlinkFaderMath() throws {
        var ch = ChannelModel(
            id: "app-test",
            name: "Music",
            kind: .singleAppTap(bundleID: "com.spotify.client", appName: "Spotify"),
            sfSymbol: "music.note",
            accentHex: "#34D399"
        )
        ch.linkMonitorStream = false
        ch.monitorVolume = ChannelModel.dbToLinear(-6.0)
        ch.streamVolume = ChannelModel.dbToLinear(-12.0)

        // Enabling link must NOT snap either fader to equal!
        ch.setLinkMonitorStream(true)
        XCTAssertEqual(ch.gainDb(for: .monitor), -6.0, accuracy: 0.05)
        XCTAssertEqual(ch.gainDb(for: .stream), -12.0, accuracy: 0.05)
        XCTAssertEqual(ch.linkOffsetDb, -6.0, accuracy: 0.05)

        // Moving Monitor UP +3 dB shifts Stream UP +3 dB
        ch.setGainDb(-3.0, for: .monitor)
        XCTAssertEqual(ch.gainDb(for: .monitor), -3.0, accuracy: 0.05)
        XCTAssertEqual(ch.gainDb(for: .stream), -9.0, accuracy: 0.05)

        // Moving Stream DOWN to -20 dB shifts Monitor DOWN to -14 dB
        ch.setGainDb(-20.0, for: .stream)
        XCTAssertEqual(ch.gainDb(for: .stream), -20.0, accuracy: 0.05)
        XCTAssertEqual(ch.gainDb(for: .monitor), -14.0, accuracy: 0.05)

        // Clamping at ceiling preserves stored offset when reversing direction
        ch.setVolume(1.5, for: .monitor) // +3.52 dB
        XCTAssertEqual(ch.monitorVolume, 1.5, accuracy: 0.001)
        XCTAssertEqual(ch.gainDb(for: .stream), ch.gainDb(for: .monitor) - 6.0, accuracy: 0.1)
        XCTAssertEqual(ch.linkOffsetDb, -6.0, accuracy: 0.05)

        // Moving Stream to ceiling clamps cleanly, then pulling back preserves offset
        ch.setVolume(1.5, for: .stream)
        XCTAssertEqual(ch.streamVolume, 1.5, accuracy: 0.001)
        XCTAssertEqual(ch.monitorVolume, 1.5, accuracy: 0.001)
        XCTAssertEqual(ch.linkOffsetDb, -6.0, accuracy: 0.05)
        ch.setGainDb(-10.0, for: .stream)
        XCTAssertEqual(ch.gainDb(for: .monitor), -4.0, accuracy: 0.05)

        // Unlinking makes both faders independent again
        ch.setLinkMonitorStream(false)
        ch.setGainDb(0.0, for: .monitor)
        XCTAssertEqual(ch.gainDb(for: .stream), -10.0, accuracy: 0.05)

        // Legacy config without linkOffsetDb initializes offset from existing volumes
        let legacyJSON = """
        {
          "id": "legacy",
          "name": "Legacy",
          "kind": { "appTap": { "bundleID": "com.apple.Music", "appName": "Apple Music" } },
          "sfSymbol": "music.note",
          "accentHex": "#34D399",
          "monitorVolume": 0.5,
          "streamVolume": 1.0,
          "linkMonitorStream": true
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(ChannelModel.self, from: legacyJSON)
        XCTAssertTrue(decoded.linkMonitorStream)
        XCTAssertEqual(decoded.linkOffsetDb, 6.02, accuracy: 0.1)
        XCTAssertEqual(decoded.kind.tappedApps, [TappedApp(bundleID: "com.apple.Music", appName: "Apple Music")])
    }

    func testMultiAppChannelKindPersistence() throws {
        let apps = [
            TappedApp(bundleID: "com.spotify.client", appName: "Spotify"),
            TappedApp(bundleID: "com.apple.Music", appName: "Apple Music")
        ]
        let kind: ChannelKind = .appTap(apps: apps)
        let encoded = try JSONEncoder().encode(kind)
        let decoded = try JSONDecoder().decode(ChannelKind.self, from: encoded)
        XCTAssertEqual(decoded.tappedApps, apps)
        XCTAssertEqual(decoded.tappedBundleIDs, ["com.spotify.client", "com.apple.Music"])
    }

    func testMicrophoneLibraryAutoDetectionAndBundledImages() {
        XCTAssertEqual(MicrophoneLibrary.all.count, 20)

        for mic in MicrophoneLibrary.all {
            XCTAssertNotNil(MicImageLoader.imageURL(forImageName: mic.imageName), "Missing bundled image for \(mic.id)")
            XCTAssertNotNil(MicImageLoader.image(forImageName: mic.imageName), "Failed to load image for \(mic.id)")
        }

        // Exact USB mic detections
        if case .exactMic(let mv7, _) = MicrophoneLibrary.detect(deviceName: "Shure MV7+") {
            XCTAssertEqual(mv7.id, "shure-mv7-plus")
        } else { XCTFail("Expected Shure MV7+ detection") }

        if case .exactMic(let podmicUSB, _) = MicrophoneLibrary.detect(deviceName: "RØDE PodMic USB") {
            XCTAssertEqual(podmicUSB.id, "rode-podmic-usb")
        } else { XCTFail("Expected PodMic USB detection") }

        if case .exactMic(let wave3, _) = MicrophoneLibrary.detect(deviceName: "Elgato Wave:3", manufacturer: "Elgato") {
            XCTAssertEqual(wave3.id, "elgato-wave-3")
        } else { XCTFail("Expected Wave:3 detection") }

        if case .exactMic(let yeti, _) = MicrophoneLibrary.detect(deviceName: "Yeti Stereo Microphone", manufacturer: "Blue Microphones") {
            XCTAssertEqual(yeti.id, "blue-yeti")
        } else { XCTFail("Expected Blue Yeti detection") }

        if case .exactMic(let quad, _) = MicrophoneLibrary.detect(deviceName: "HyperX QuadCast 2") {
            XCTAssertEqual(quad.id, "hyperx-quadcast-2")
        } else { XCTFail("Expected HyperX QuadCast 2 detection") }

        // XLR interface detections
        if case .xlrInterface(let ifaceID, let iface, _, _, let suggested) = MicrophoneLibrary.detect(deviceName: "Scarlett 4i4 USB", manufacturer: "Focusrite") {
            XCTAssertEqual(ifaceID, "focusrite-scarlett-4i4-3rd")
            XCTAssertEqual(iface, "Focusrite Scarlett 4i4 (3rd Gen)")
            XCTAssertTrue(suggested.contains("shure-sm7b"))
        } else { XCTFail("Expected Focusrite Scarlett XLR detection") }

        if case .xlrInterface(let ifaceID, let iface, _, _, _) = MicrophoneLibrary.detect(deviceName: "Wave XLR", manufacturer: "Elgato") {
            XCTAssertEqual(ifaceID, "elgato-wave-xlr")
            XCTAssertEqual(iface, "Elgato Wave XLR")
        } else { XCTFail("Expected Elgato Wave XLR detection") }

        if case .xlrInterface(let ifaceID, let iface, _, _, _) = MicrophoneLibrary.detect(deviceName: "RØDECaster Pro II") {
            XCTAssertEqual(ifaceID, "rode-rodecaster-pro-2")
            XCTAssertEqual(iface, "RØDE RØDECaster Pro II")
        } else { XCTFail("Expected RØDECaster detection") }

        // Verify all 20 bundled mic PNGs have true transparent outer corners
        for mic in MicrophoneLibrary.all {
            if let img = MicImageLoader.image(forImageName: mic.imageName),
               let tiff = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff) {
                XCTAssertEqual(rep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1.0, 0.0, accuracy: 0.01, "Expected transparent corner on \(mic.id)")
            }
        }
    }

    func testInterfaceLibraryAutoDetectionBundledPNGsAndOnboardingMigration() throws {
        XCTAssertEqual(InterfaceLibrary.all.count, 20)

        for iface in InterfaceLibrary.all {
            XCTAssertNotNil(InterfaceImageLoader.imageURL(forImageName: iface.imageName), "Missing bundled PNG for \(iface.id)")
            let img = try XCTUnwrap(InterfaceImageLoader.image(forImageName: iface.imageName), "Failed to load PNG for \(iface.id)")
            if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                XCTAssertEqual(rep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1.0, 0.0, accuracy: 0.01, "Expected transparent corner on \(iface.id)")
            }
        }

        let cases: [(String, String, String)] = [
            ("Scarlett Solo USB", "Focusrite", "focusrite-scarlett-solo-3rd"),
            ("Scarlett Solo 4th Gen", "Focusrite", "focusrite-scarlett-solo-4th"),
            ("Scarlett 2i2 USB", "Focusrite", "focusrite-scarlett-2i2-3rd"),
            ("Scarlett 2i2 4th Gen", "Focusrite", "focusrite-scarlett-2i2-4th"),
            ("Scarlett 4i4 USB", "Focusrite", "focusrite-scarlett-4i4-3rd"),
            ("Scarlett 4i4 4th Gen", "Focusrite", "focusrite-scarlett-4i4-4th"),
            ("Scarlett 18i20 4th Gen", "Focusrite", "focusrite-scarlett-18i20-4th"),
            ("Vocaster One", "Focusrite", "focusrite-vocaster-one"),
            ("Vocaster Two", "Focusrite", "focusrite-vocaster-two"),
            ("Clarett+ 2Pre", "Focusrite", "focusrite-clarett-plus-2pre"),
            ("Wave XLR", "Elgato", "elgato-wave-xlr"),
            ("RØDECaster Pro II", "RØDE", "rode-rodecaster-pro-2"),
            ("RØDECaster Duo", "RØDE", "rode-rodecaster-duo"),
            ("Audient iD4", "Audient", "audient-id4-mk2"),
            ("EVO 4", "Audient", "audient-evo-4"),
            ("Volt 2", "Universal Audio", "ua-volt-2"),
            ("Apollo Twin X", "Universal Audio", "ua-apollo-twin-x"),
            ("SSL 2+ MKII", "Solid State Logic", "ssl-2-plus-mk2"),
            ("MOTU M2", "MOTU", "motu-m2"),
            ("Shure MVX2U", "Shure", "shure-mvx2u")
        ]
        for (name, mfg, expectedID) in cases {
            XCTAssertEqual(
                InterfaceLibrary.detect(deviceName: name, manufacturer: mfg)?.id,
                expectedID,
                "Failed detection for \(name)"
            )
        }

        // Fresh install defaults onboardingCompleted == false; legacy JSON migrates to true
        let fresh = AppPreferences()
        XCTAssertFalse(fresh.onboardingCompleted)

        let legacyJSON = #"{"launchAtLogin":true,"autoCheckUpdates":false}"#.data(using: .utf8)!
        let migrated = try JSONDecoder().decode(AppPreferences.self, from: legacyJSON)
        XCTAssertTrue(migrated.onboardingCompleted)
        XCTAssertTrue(migrated.launchAtLogin)
        XCTAssertFalse(migrated.autoCheckUpdates)
    }

    @MainActor
    func testUnifiedMonitorLatencyAlignment() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("voxcore-latency-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let state = AppState(dataDirectoryOverride: tmp, startEngineAndServer: false)
        XCTAssertEqual(state.bufferFrames, 64)
        XCTAssertEqual(state.sampleRate, 48000, accuracy: 0.1)
        XCTAssertEqual(state.latencyMs, 3.67, accuracy: 0.02)

        let mic = try XCTUnwrap(state.channels.first(where: { $0.kind.isHardware }))
        let breakdown = state.buildLatencyBreakdownDict(for: mic)
        let monMs = try XCTUnwrap(breakdown["monitorTotalMs"] as? Double)
        XCTAssertEqual(state.latencyMs, monMs, accuracy: 0.001)

        var rawMic = mic
        rawMic.monitorTapMode = .raw
        state.channelDidMutate(rawMic)
        XCTAssertEqual(state.latencyMs, 2.67, accuracy: 0.02)

        var dspMic = state.channels[0]
        dspMic.monitorTapMode = .dspOnly
        state.channelDidMutate(dspMic)
        state.setBufferFrames(128)
        XCTAssertEqual(state.latencyMs, 6.33, accuracy: 0.02)
    }

    @MainActor
    func testFrozenMCPToolCountAndTransientCaptureState() throws {
        XCTAssertEqual(VoxCoreMCPServer.toolCount, 50)

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("voxcore-transient-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let state = AppState(dataDirectoryOverride: tmp, startEngineAndServer: false)
        state.expandedChainStageID = "compressor"
        state.studioScrollTarget = "chain"
        state.addAppPreselectedBundleIDs = ["com.spotify.client", "com.apple.Music"]
        state.addAppPreselectedGroupName = "Stream Audio"
        state.addAppExcludedBundleIDs = ["com.example.hidden"]
        state.saveConfiguration()

        let cfgURL = tmp.appendingPathComponent("config.json")
        let cfgText = try String(contentsOf: cfgURL, encoding: .utf8)
        XCTAssertFalse(cfgText.contains("expandedChainStageID"))
        XCTAssertFalse(cfgText.contains("addAppExcludedBundleIDs"))
        XCTAssertFalse(cfgText.contains("com.example.hidden"))
    }

    func testExpandedPreferencesTokenRotationAndVoiceLabRetention() throws {
        // Legacy JSON migrates cleanly with sensible defaults
        let legacyJSON = #"{"launchAtLogin":false,"autoCheckUpdates":true}"#.data(using: .utf8)!
        let migrated = try JSONDecoder().decode(AppPreferences.self, from: legacyJSON)
        XCTAssertTrue(migrated.showMenuBarIcon)
        XCTAssertTrue(migrated.keepAliveInMenuBar)
        XCTAssertFalse(migrated.autoDownloadUpdates)
        XCTAssertEqual(migrated.updateChannel, "stable")
        XCTAssertEqual(migrated.voiceLabDefaultDurationSeconds, 5.0, accuracy: 0.01)
        XCTAssertEqual(migrated.voiceLabMaxTakes, 0)

        // Full round-trip
        let full = AppPreferences(
            launchAtLogin: true,
            autoCheckUpdates: false,
            onboardingCompleted: true,
            showMenuBarIcon: false,
            keepAliveInMenuBar: false,
            autoDownloadUpdates: true,
            updateChannel: "dev",
            voiceLabDefaultDurationSeconds: 10.0,
            voiceLabMaxTakes: 25
        )
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: JSONEncoder().encode(full))
        XCTAssertEqual(decoded, full)

        // Atomic 0600 token rotation
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("voxcore-settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let t1 = try VoxCoreStorage.loadOrCreateMCPToken(baseDir: tmp)
        let t2 = try VoxCoreStorage.rotateMCPToken(baseDir: tmp)
        XCTAssertNotEqual(t1, t2)
        XCTAssertEqual(t2.count, 64)
        let attrs = try FileManager.default.attributesOfItem(atPath: VoxCoreStorage.mcpTokenURL(baseDir: tmp).path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        // Voice Lab retention prunes oldest takes & updates index.json
        let store = VoiceLabStore(directory: tmp.appendingPathComponent("TestRecordings", isDirectory: true))
        let samples = [Float](repeating: 0.1, count: 4800)
        let metrics = VoiceLabAnalyzer.analyze(rawL: samples, rawR: samples, procL: samples, procR: samples, sampleRate: 48000)
        let audio = VoiceLabCapturedAudio(rawL: samples, rawR: samples, procL: samples, procR: samples, sampleRate: 48000, metrics: metrics)
        let hw = VoiceLabHardwareSnapshot(
            channelId: "mic-1", channelName: "SM7B Mic",
            inputDeviceUID: "u", inputDeviceName: "Scarlett", inputMode: "Mono Ch 1",
            inputGainDb: 0, monitorOutputUID: "m", monitorOutputName: "Headphones",
            routing: VoiceLabRoutingSnapshot(
                monitorVolume: 1, streamVolume: 1, micFXVolume: 1,
                mutedMonitor: false, mutedStream: false, mutedMicFX: false, driverLoaded: true
            )
        )
        let dspSnap = VoiceLabDSPSnapshot(
            activePresetName: "Raw", bypassAll: true,
            voiceIsolationEnabled: false, voiceIsolationStrength: 0.5,
            settings: DSPSettingsModel()
        )
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0..<4 {
            try store.saveTake(audio: audio, hardware: hw, dsp: dspSnap, plugins: [], bufferFrames: 64, label: "Take \(i)", date: base.addingTimeInterval(Double(i * 10)))
        }
        XCTAssertEqual(store.loadAllTakes().count, 4)
        let removed = store.enforceRetention(maxTakes: 2)
        XCTAssertEqual(removed, 2)
        let remaining = store.loadAllTakes()
        XCTAssertEqual(remaining.count, 2)
        XCTAssertEqual(remaining.map(\.snapshot.label), ["Take 3", "Take 2"])
        XCTAssertEqual(store.readIndexEntries().count, 2)
    }

    func testGlinkFeedbackConfigAndReportsTabMapping() throws {
        XCTAssertEqual(SettingsTab.from(actionKey: "reports"), .reports)
        XCTAssertEqual(SettingsTab.from(actionKey: "my_reports"), .reports)
        XCTAssertEqual(SettingsTab.from(actionKey: "My Reports"), .reports)
        XCTAssertEqual(SettingsTab.from(actionKey: "feedback"), .reports)

        XCTAssertNil(GlinkFeedbackService.makeConfiguration(intakeKey: nil))
        XCTAssertNil(GlinkFeedbackService.makeConfiguration(intakeKey: "   "))

        let stableCfg = try XCTUnwrap(
            GlinkFeedbackService.makeConfiguration(
                intakeKey: "gl_intake_test_0123456789",
                isDevBuild: false,
                appVersion: "1.4.1"
            )
        )
        XCTAssertTrue(stableCfg.isIntake)
        XCTAssertEqual(stableCfg.channelSlug, "stable")

        let devCfg = try XCTUnwrap(
            GlinkFeedbackService.makeConfiguration(
                intakeKey: "gl_intake_test_0123456789",
                isDevBuild: true,
                appVersion: "1.4.1-dev"
            )
        )
        XCTAssertTrue(devCfg.isIntake)
        XCTAssertEqual(devCfg.channelSlug, "beta")

        let diag = GlinkFeedbackService.formatDiagnostics(
            appVersion: "1.4.1",
            sampleRate: 48000,
            bufferFrames: 64,
            latencyMs: 3.67,
            driverSummary: "v1.4.1 live",
            channelCount: 3,
            detectedRig: "SM7B Mic"
        )
        XCTAssertTrue(diag.contains("48 kHz"))
        XCTAssertTrue(diag.contains("64 frames"))
        XCTAssertTrue(diag.contains("3.67 ms"))
        XCTAssertTrue(diag.contains("v1.4.1 live"))
        XCTAssertFalse(diag.contains("gl_intake_"))
    }

    func testMixerSplitLayoutWholeLaneMath() {
        XCTAssertEqual(MixerSplitLayout.fitWidth(for: 4), 586, accuracy: 0.01)
        XCTAssertEqual(MixerSplitLayout.autoDeckWidth(windowWidth: 1080, laneCount: 4), 586, accuracy: 0.01)
        XCTAssertEqual(MixerSplitLayout.visibleLaneCount(deckWidth: 586, laneCount: 4), 4)
        XCTAssertEqual(MixerSplitLayout.laneWidth(deckWidth: 586, laneCount: 4), 138, accuracy: 0.01)

        // 8 lanes at 1080 caps to 4 full lanes (leaving >=440 workspace + 1 divider)
        XCTAssertEqual(MixerSplitLayout.autoDeckWidth(windowWidth: 1080, laneCount: 8), 586, accuracy: 0.01)
        XCTAssertEqual(MixerSplitLayout.visibleLaneCount(deckWidth: 586, laneCount: 8), 4)

        // Snapping within 10pt of fit(n)
        XCTAssertEqual(MixerSplitLayout.snapDeckWidth(580, windowWidth: 1080, laneCount: 4), 586, accuracy: 0.01)
        XCTAssertEqual(MixerSplitLayout.snapDeckWidth(448, windowWidth: 1080, laneCount: 4), 442, accuracy: 0.01)
        XCTAssertEqual(MixerSplitLayout.snapDeckWidth(380, windowWidth: 1080, laneCount: 4), 380, accuracy: 0.01)

        // 1 lane still keeps minimum 298pt deck width
        XCTAssertEqual(MixerSplitLayout.autoDeckWidth(windowWidth: 1080, laneCount: 1), 298, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(1080 - MixerSplitLayout.dividerWidth - MixerSplitLayout.autoDeckWidth(windowWidth: 1080, laneCount: 8), 440)
    }

    func testChannelModelRackBypassAndPresetCodableMigration() throws {
        // Legacy JSON without rackBypassed / presetName migrates cleanly
        let legacyJSON = """
        {
          "id": "app-legacy",
          "name": "Spotify",
          "kind": { "appTap": { "bundleID": "com.spotify.client", "appName": "Spotify" } },
          "sfSymbol": "music.note",
          "accentHex": "#78B6FF"
        }
        """.data(using: .utf8)!
        let migrated = try JSONDecoder().decode(ChannelModel.self, from: legacyJSON)
        XCTAssertFalse(migrated.rackBypassed)
        XCTAssertNil(migrated.presetName)
        XCTAssertFalse(migrated.isPassThrough)

        var ch = migrated
        ch.rackBypassed = true
        ch.presetName = "Podcast Clean"
        ch.fxSlots = [
            FXSlotModel(id: "s1", plugin: PluginScanner.appleSoundIsolationPlugin(), bypassed: false)
        ]
        ch.dsp.bypassAll = true
        ch.voiceIsolationEnabled = false
        XCTAssertTrue(ch.isPassThrough, "All three sections inactive -> Pass-Through")

        let data = try JSONEncoder().encode(ch)
        let roundTripped = try JSONDecoder().decode(ChannelModel.self, from: data)
        XCTAssertTrue(roundTripped.rackBypassed)
        XCTAssertEqual(roundTripped.presetName, "Podcast Clean")
        XCTAssertEqual(roundTripped.fxSlots.first?.bypassed, false, "Individual slot bypass must survive rack bypass")
    }

    @MainActor
    func testVoiceLabApplyAuditionAlwaysTargetsHardwareMic() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("voxcore-lab-apply-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let state = AppState(dataDirectoryOverride: tmp, startEngineAndServer: false)
        let appChannel = try XCTUnwrap(state.channels.first(where: { !$0.kind.isHardware }))
        let micChannel = try XCTUnwrap(state.channels.first(where: { $0.kind.isHardware }))
        let originalAppBypass = appChannel.dsp.bypassAll
        let originalAppGain = appChannel.dsp.inputGainDb
        let originalMicGain = micChannel.dsp.inputGainDb
        let originalMicFader = micChannel.monitorVolume

        state.selectedChannelID = appChannel.id
        var testDSP = SM7BPresets.all[1].dsp
        testDSP.inputGainDb = 9.5
        state.updateAuditionDSP(testDSP)

        // Calling apply with an App Group ID MUST target hardware mic and leave App Group untouched
        state.applyAuditionToLiveMic(channelID: appChannel.id)
        let updatedApp = try XCTUnwrap(state.channels.first(where: { $0.id == appChannel.id }))
        let updatedMic = try XCTUnwrap(state.channels.first(where: { $0.id == micChannel.id }))
        XCTAssertEqual(updatedApp.dsp.bypassAll, originalAppBypass)
        XCTAssertEqual(updatedApp.dsp.inputGainDb, originalAppGain, accuracy: 0.001)
        XCTAssertEqual(updatedMic.dsp.inputGainDb, 9.5, accuracy: 0.001)
        XCTAssertEqual(updatedMic.monitorVolume, originalMicFader, accuracy: 0.001)

        // Undo reverts mic back cleanly
        XCTAssertTrue(state.canUndoLiveMicApply)
        state.undoApplyAuditionToLiveMic()
        let revertedMic = try XCTUnwrap(state.channels.first(where: { $0.id == micChannel.id }))
        XCTAssertEqual(revertedMic.dsp.inputGainDb, originalMicGain, accuracy: 0.001)
    }
}
