import Foundation
import GlinkKit

public enum GlinkFeedbackService {
    public static let ownerUsername = "kitze"
    public static let projectSlug = "powerwave"

    public static func resolveIntakeKey(
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        let candidates = [
            bundle.object(forInfoDictionaryKey: "GlinkIntakeKey") as? String,
            environment["POWERWAVE_GLINK_INTAKE_KEY"],
            environment["GLINK_INTAKE_KEY"],
        ]
        for candidate in candidates {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
               !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }

    public static func makeConfiguration(
        intakeKey: String?,
        isDevBuild: Bool = VoxCoreStorage.isDevBuild,
        appVersion: String = VoxCoreStorage.appVersion,
        diagnosticsProvider: (@Sendable () async -> String?)? = nil
    ) -> GlinkConfiguration? {
        guard let trimmed = intakeKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return try? GlinkConfiguration.intake(
            username: ownerUsername,
            slug: projectSlug,
            intakeKey: trimmed,
            channel: isDevBuild ? "beta" : "stable",
            appVersion: appVersion,
            diagnosticsProvider: diagnosticsProvider,
            includeDiagnosticsByDefault: false
        )
    }

    public static func formatDiagnostics(
        appVersion: String,
        sampleRate: Double,
        bufferFrames: UInt32,
        latencyMs: Double,
        driverSummary: String,
        channelCount: Int,
        detectedRig: String?
    ) -> String {
        let khz = sampleRate / 1000.0
        let rateLabel = khz == floor(khz) ? "\(Int(khz)) kHz" : String(format: "%.1f kHz", khz)
        var lines = [
            "App: PowerWave \(appVersion)",
            "Audio: \(rateLabel), \(bufferFrames) frames, \(String(format: "%.2f", latencyMs)) ms monitor latency",
            "HAL Driver: \(driverSummary)",
            "Channels: \(channelCount)",
        ]
        if let rig = detectedRig?.trimmingCharacters(in: .whitespacesAndNewlines), !rig.isEmpty {
            lines.append("Hardware: \(rig)")
        }
        return lines.joined(separator: "\n")
    }
}
