import Foundation
import CryptoKit
import Darwin

public enum VoxCoreStorage {
    public static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "io.kitze.powerwave"
    }

    public static var isDevBuild: Bool {
        let env = ProcessInfo.processInfo.environment
        return bundleIdentifier.hasSuffix(".dev") || env["POWERWAVE_DEV"] == "1" || env["VOXCORE_DEV"] == "1"
    }

    public static var defaultControlPort: UInt16 {
        isDevBuild ? 48956 : 48955
    }

    private static func cliArgumentValue(_ flag: String) -> String? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        let val = args[idx + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        return val.isEmpty ? nil : val
    }

    public static func appSupportDirectory(
        bundleIdentifier: String = VoxCoreStorage.bundleIdentifier,
        envOverride: String? = (ProcessInfo.processInfo.environment["POWERWAVE_DATA_DIR"] ?? ProcessInfo.processInfo.environment["VOXCORE_DATA_DIR"])
    ) -> URL {
        if let override = envOverride, !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        if let cliDir = cliArgumentValue("--data-dir") {
            return URL(fileURLWithPath: cliDir, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let folder = bundleIdentifier.hasSuffix(".dev") ? "PowerWave Dev" : "PowerWave"
        return base.appendingPathComponent(folder, isDirectory: true)
    }

    public static func stableConfigURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base
            .appendingPathComponent("PowerWave", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    public static func recordingsDirectory(baseDir: URL = appSupportDirectory()) -> URL {
        baseDir.appendingPathComponent("TestRecordings", isDirectory: true)
    }

    public static func mcpTokenURL(baseDir: URL = appSupportDirectory()) -> URL {
        baseDir.appendingPathComponent("mcp-token")
    }

    public static func readMCPToken(baseDir: URL = appSupportDirectory()) -> String? {
        let url = mcpTokenURL(baseDir: baseDir)
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Loads the persisted MCP Bearer token or atomically creates a new 64-char hex token with mode `0600`.
    public static func loadOrCreateMCPToken(baseDir: URL = appSupportDirectory()) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        let tokenURL = mcpTokenURL(baseDir: baseDir)

        if let existing = readMCPToken(baseDir: baseDir) {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenURL.path)
            return existing
        }

        return try writeFreshMCPToken(baseDir: baseDir)
    }

    /// Atomically replaces the MCP Bearer token with a new 64-char hex token (mode `0600`).
    public static func rotateMCPToken(baseDir: URL = appSupportDirectory()) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        return try writeFreshMCPToken(baseDir: baseDir)
    }

    public static func voxcoreMCPCLIPath() -> String {
        let localBin = (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin/powerwave-mcp")
        if FileManager.default.isExecutableFile(atPath: localBin) {
            return localBin
        }
        return Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/powerwave-mcp").path
    }

    private static func writeFreshMCPToken(baseDir: URL) throws -> String {
        let tokenURL = mcpTokenURL(baseDir: baseDir)
        let key = SymmetricKey(size: .bits256)
        let token = key.withUnsafeBytes { bytes in
            bytes.map { String(format: "%02x", $0) }.joined()
        }

        let tmpURL = baseDir.appendingPathComponent(".mcp-token.\(UUID().uuidString).tmp")
        let fd = Darwin.open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            let err = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: [
                NSLocalizedDescriptionKey: "Failed to open temporary MCP token file: \(String(cString: strerror(err)))"
            ])
        }

        let payload = Array((token + "\n").utf8)
        var written = 0
        var writeError: Int32 = 0
        payload.withUnsafeBytes { buf in
            guard let base = buf.baseAddress else { return }
            while written < payload.count {
                let n = Darwin.write(fd, base.advanced(by: written), payload.count - written)
                if n > 0 {
                    written += n
                } else if n == -1 && errno == EINTR {
                    continue
                } else {
                    writeError = errno
                    break
                }
            }
        }
        if writeError == 0 && Darwin.fsync(fd) != 0 {
            writeError = errno
        }
        Darwin.close(fd)

        if writeError != 0 {
            Darwin.unlink(tmpURL.path)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(writeError), userInfo: [
                NSLocalizedDescriptionKey: "Failed to write MCP token file: \(String(cString: strerror(writeError)))"
            ])
        }

        if Darwin.rename(tmpURL.path, tokenURL.path) != 0 {
            let err = errno
            Darwin.unlink(tmpURL.path)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: [
                NSLocalizedDescriptionKey: "Failed to move MCP token file into place: \(String(cString: strerror(err)))"
            ])
        }
        Darwin.chmod(tokenURL.path, S_IRUSR | S_IWUSR)
        return token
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
