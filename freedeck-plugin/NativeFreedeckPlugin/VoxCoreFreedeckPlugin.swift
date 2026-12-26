// Drop-in Swift client for embedding VoxCore directly as a NativeFreedeckPlugin
// if you ever want first-party Swift integration alongside FreedeckWaveLinkPlugin.
// Note: com.kitze.voxcore.sdPlugin already works immediately in Freedeck without rebuilding Freedeck.

import Foundation

public struct VoxCoreChannelState: Codable, Sendable {
    public let id: String
    public let name: String
    public let isHardware: Bool
    public let monitorVolume: Double
    public let streamVolume: Double
    public let micFXVolume: Double
    public let mutedMonitor: Bool
    public let mutedStream: Bool
    public let mutedMicFX: Bool
    public let inputGainDb: Double
    public let dspBypassed: Bool
    public let voiceIsolationEnabled: Bool
    public let voiceIsolationStrength: Double
}

public struct VoxCoreStateSnapshot: Codable, Sendable {
    public let app: String
    public let version: String
    public let activePreset: String
    public let presets: [String]
    public let driverLoaded: Bool
    public let latencyMs: Double
    public let monitorOutputName: String
    public let channels: [VoxCoreChannelState]
}

public final class VoxCoreClient: @unchecked Sendable {
    public let baseURL: URL

    public init(port: UInt16 = 48955) {
        self.baseURL = URL(string: "http://127.0.0.1:\(port)")!
    }

    public func fetchState() async throws -> VoxCoreStateSnapshot {
        let (data, _) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("api/state"))
        return try JSONDecoder().decode(VoxCoreStateSnapshot.self, from: data)
    }

    public func sendAction(_ payload: [String: Any]) async throws {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/action"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        _ = try await URLSession.shared.data(for: req)
    }

    public func toggleMute(channelId: String = "mic-1", bus: String = "all") async throws {
        try await sendAction(["action": "toggle_mute", "channelId": channelId, "bus": bus])
    }

    public func adjustVolume(channelId: String = "mic-1", bus: String = "monitor", delta: Double) async throws {
        try await sendAction(["action": "set_volume", "channelId": channelId, "bus": bus, "delta": delta])
    }

    public func adjustGain(channelId: String = "mic-1", deltaDb: Double) async throws {
        try await sendAction(["action": "set_input_gain", "channelId": channelId, "deltaDb": deltaDb])
    }

    public func toggleVoiceIsolation(channelId: String = "mic-1") async throws {
        try await sendAction(["action": "toggle_voice_isolation", "channelId": channelId])
    }

    public func cyclePreset(channelId: String = "mic-1") async throws {
        try await sendAction(["action": "apply_preset", "channelId": channelId, "preset": "next"])
    }
}
