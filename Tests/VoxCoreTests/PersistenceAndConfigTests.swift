import XCTest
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
        let stableDir = VoxCoreStorage.appSupportDirectory(bundleIdentifier: "com.kitze.voxcore", envOverride: nil)
        let devDir = VoxCoreStorage.appSupportDirectory(bundleIdentifier: "com.kitze.voxcore.dev", envOverride: nil)
        XCTAssertEqual(stableDir.lastPathComponent, "VoxCore")
        XCTAssertEqual(devDir.lastPathComponent, "VoxCore Dev")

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
    }
}
