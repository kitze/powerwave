import Foundation
import AppKit

public struct DriverBundleVersion: Equatable {
    public let shortVersion: String
    public let buildVersion: String

    public init(shortVersion: String, buildVersion: String) {
        self.shortVersion = shortVersion
        self.buildVersion = buildVersion
    }

    public var display: String {
        if buildVersion.isEmpty || buildVersion == shortVersion {
            return shortVersion
        }
        return "\(shortVersion) (\(buildVersion))"
    }
}

public enum DriverStatus: Equatable {
    case notInstalled(bundled: DriverBundleVersion?)
    case updateAvailable(installed: DriverBundleVersion, bundled: DriverBundleVersion)
    case installedNotLoaded(version: DriverBundleVersion)
    case upToDate(version: DriverBundleVersion)

    public var needsUpdate: Bool {
        if case .updateAvailable = self { return true }
        return false
    }

    public var needsAttention: Bool {
        switch self {
        case .updateAvailable, .notInstalled, .installedNotLoaded: return true
        case .upToDate: return false
        }
    }

    public var isLoaded: Bool {
        switch self {
        case .upToDate, .updateAvailable: return true
        case .notInstalled, .installedNotLoaded: return false
        }
    }
}

public enum DriverInstaller {
    public static let installedDriverPath = "/Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver"
    public static let freedeckPluginPath = (NSHomeDirectory() as NSString)
        .appendingPathComponent("Library/Application Support/Freedeck/Plugins/io.kitze.powerwave.sdPlugin")

    public static var isDriverInstalledOnDisk: Bool {
        FileManager.default.fileExists(atPath: installedDriverPath)
    }

    public static var isDriverLoadedInCoreAudio: Bool {
        CoreAudioDevices.device(forUID: CoreAudioDevices.micFXDeviceUID) != nil &&
        CoreAudioDevices.device(forUID: CoreAudioDevices.streamDeviceUID) != nil
    }

    public static var isFreedeckPluginInstalled: Bool {
        FileManager.default.fileExists(atPath: freedeckPluginPath)
    }

    public static func locateBundledDriver() -> String? {
        let candidates: [String] = [
            Bundle.main.resourcePath.map { ($0 as NSString).appendingPathComponent("PowerWaveAudio.driver") },
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("PowerWaveAudio.driver").path,
            (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent("build/PowerWaveAudio.driver")
        ].compactMap { $0 }
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    public static func readDriverVersion(atBundlePath bundlePath: String) -> DriverBundleVersion? {
        let plistURL = URL(fileURLWithPath: bundlePath).appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any] else {
            return nil
        }
        let short = (dict["CFBundleShortVersionString"] as? String) ?? "unknown"
        let build = (dict["CFBundleVersion"] as? String) ?? ""
        return DriverBundleVersion(shortVersion: short, buildVersion: build)
    }

    public static func driverStatus(
        installedPath: String = installedDriverPath,
        bundledPath: String? = locateBundledDriver(),
        isLoaded: Bool = isDriverLoadedInCoreAudio
    ) -> DriverStatus {
        let bundledVer = bundledPath.flatMap { readDriverVersion(atBundlePath: $0) }
        guard FileManager.default.fileExists(atPath: installedPath),
              let installedVer = readDriverVersion(atBundlePath: installedPath) else {
            return .notInstalled(bundled: bundledVer)
        }
        if let bv = bundledVer, bv != installedVer {
            return .updateAvailable(installed: installedVer, bundled: bv)
        }
        if !isLoaded {
            return .installedNotLoaded(version: installedVer)
        }
        return .upToDate(version: installedVer)
    }

    /// Triggers native macOS admin prompt (Touch ID / password) to install PowerWaveAudio.driver
    /// into /Library/Audio/Plug-Ins/HAL/ and restart coreaudiod cleanly.
    /// Preserves any existing valid Developer ID signature; only falls back to ad-hoc if unverified.
    public static func installDriverPrivileged() -> (ok: Bool, message: String) {
        guard let src = locateBundledDriver() else {
            return (false, "PowerWaveAudio.driver bundle not found. Run Scripts/build-release.sh or Scripts/build-all.sh first.")
        }
        let escapedSrc = src.replacingOccurrences(of: "'", with: "'\\''")
        let shellCmd = """
        mkdir -p /Library/Audio/Plug-Ins/HAL && \
        rm -rf /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver && \
        ditto '\(escapedSrc)' /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver && \
        chown -R root:wheel /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver && \
        chmod -R 755 /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver && \
        (codesign --verify --deep --strict /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver || codesign --force --deep --sign - /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver) && \
        killall -9 coreaudiod
        """
        let scriptSrc = "do shell script \"\(shellCmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        var errInfo: NSDictionary?
        guard let script = NSAppleScript(source: scriptSrc) else {
            return (false, "Failed to prepare installer script")
        }
        _ = script.executeAndReturnError(&errInfo)
        if let err = errInfo {
            let msg = (err[NSAppleScript.errorMessage] as? String) ?? "Cancelled or failed"
            return (false, msg)
        }
        return (true, "PowerWaveAudio.driver installed and coreaudiod restarted. PowerWave MicFX & PowerWave Stream are live.")
    }

    public static func uninstallDriverPrivileged() -> (ok: Bool, message: String) {
        let shellCmd = "rm -rf /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver && killall -9 coreaudiod"
        let scriptSrc = "do shell script \"\(shellCmd)\" with administrator privileges"
        var errInfo: NSDictionary?
        _ = NSAppleScript(source: scriptSrc)?.executeAndReturnError(&errInfo)
        if let err = errInfo {
            return (false, (err[NSAppleScript.errorMessage] as? String) ?? "Failed")
        }
        return (true, "PowerWaveAudio.driver removed and coreaudiod restarted.")
    }
}
