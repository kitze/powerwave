import Foundation

public enum VoxCoreStorage {
    public static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.kitze.voxcore"
    }

    public static var isDevBuild: Bool {
        bundleIdentifier.hasSuffix(".dev") || ProcessInfo.processInfo.environment["VOXCORE_DEV"] == "1"
    }

    public static var defaultControlPort: UInt16 {
        isDevBuild ? 48956 : 48955
    }

    public static func appSupportDirectory(
        bundleIdentifier: String = VoxCoreStorage.bundleIdentifier,
        envOverride: String? = ProcessInfo.processInfo.environment["VOXCORE_DATA_DIR"]
    ) -> URL {
        if let override = envOverride, !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let folder = bundleIdentifier.hasSuffix(".dev") ? "VoxCore Dev" : "VoxCore"
        return base.appendingPathComponent(folder, isDirectory: true)
    }

    public static func stableConfigURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base
            .appendingPathComponent("VoxCore", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    public static func recordingsDirectory(baseDir: URL = appSupportDirectory()) -> URL {
        baseDir.appendingPathComponent("TestRecordings", isDirectory: true)
    }

    /// Copies the Stable `config.json` into a Dev namespace, backing up any existing Dev config
    /// and rewriting `apiPort` from `48955` to `48956` so Dev never collides with Stable.
    @discardableResult
    public static func importStableConfigToDev(
        sourceConfigURL: URL = stableConfigURL(),
        destConfigURL: URL
    ) throws -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceConfigURL.path) else { return false }

        let data = try Data(contentsOf: sourceConfigURL)
        var config = try JSONDecoder().decode(AppConfiguration.self, from: data)
        if config.apiPort == 48955 {
            config.apiPort = 48956
        }

        let destDir = destConfigURL.deletingLastPathComponent()
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        if fm.fileExists(atPath: destConfigURL.path) {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let backupURL = destDir.appendingPathComponent("config.backup-\(formatter.string(from: Date())).json")
            try? fm.copyItem(at: destConfigURL, to: backupURL)
        }

        let outData = try JSONEncoder().encode(config)
        try outData.write(to: destConfigURL, options: .atomic)
        return true
    }

    public static var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    public static var gitCommit: String {
        (Bundle.main.infoDictionary?["BuildCommit"] as? String) ?? "dev"
    }
}
