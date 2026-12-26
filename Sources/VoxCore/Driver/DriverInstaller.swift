import Foundation
import AppKit

public enum DriverInstaller {
    public static let installedDriverPath = "/Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver"
    public static let freedeckPluginPath = (NSHomeDirectory() as NSString)
        .appendingPathComponent("Library/Application Support/Freedeck/Plugins/com.kitze.voxcore.sdPlugin")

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
        let candidates = [
            Bundle.main.resourcePath.map { ($0 as NSString).appendingPathComponent("VoxCoreAudio.driver") },
            "/Users/kitze/.gemini/antigravity/scratch/voxcore/build/VoxCoreAudio.driver",
            (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent("build/VoxCoreAudio.driver")
        ].compactMap { $0 }
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Triggers native macOS admin prompt (Touch ID / password) to install VoxCoreAudio.driver
    /// into /Library/Audio/Plug-Ins/HAL/ and restart coreaudiod cleanly.
    public static func installDriverPrivileged() -> (ok: Bool, message: String) {
        guard let src = locateBundledDriver() else {
            return (false, "VoxCoreAudio.driver bundle not found. Run scripts/build-all.sh first.")
        }
        let escapedSrc = src.replacingOccurrences(of: "'", with: "'\\''")
        let shellCmd = """
        mkdir -p /Library/Audio/Plug-Ins/HAL && \
        rm -rf /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver && \
        cp -R '\(escapedSrc)' /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver && \
        chown -R root:wheel /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver && \
        chmod -R 755 /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver && \
        codesign --force --deep --sign - /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver && \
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
        return (true, "VoxCoreAudio.driver installed and coreaudiod restarted. VoxCore MicFX & VoxCore Stream are live.")
    }

    public static func uninstallDriverPrivileged() -> (ok: Bool, message: String) {
        let shellCmd = "rm -rf /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver && killall -9 coreaudiod"
        let scriptSrc = "do shell script \"\(shellCmd)\" with administrator privileges"
        var errInfo: NSDictionary?
        _ = NSAppleScript(source: scriptSrc)?.executeAndReturnError(&errInfo)
        if let err = errInfo {
            return (false, (err[NSAppleScript.errorMessage] as? String) ?? "Failed")
        }
        return (true, "VoxCoreAudio.driver removed.")
    }
}
