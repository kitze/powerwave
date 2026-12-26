import Foundation

public struct VoicePreset: Codable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let tag: String
    public let isBuiltIn: Bool
    public let voiceIsolation: Bool
    public let voiceIsolationStrength: Float
    public let dsp: DSPSettingsModel
    public let monitorTapMode: MonitorTapMode?

    public init(
        id: String,
        name: String,
        tag: String,
        isBuiltIn: Bool = true,
        voiceIsolation: Bool,
        voiceIsolationStrength: Float,
        dsp: DSPSettingsModel,
        monitorTapMode: MonitorTapMode? = nil
    ) {
        self.id = id
        self.name = name
        self.tag = tag
        self.isBuiltIn = isBuiltIn
        self.voiceIsolation = voiceIsolation
        self.voiceIsolationStrength = voiceIsolationStrength
        self.dsp = dsp
        self.monitorTapMode = monitorTapMode
    }

    enum CodingKeys: String, CodingKey {
        case id, name, tag, isBuiltIn, voiceIsolation, voiceIsolationStrength, dsp, monitorTapMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        tag = try c.decodeIfPresent(String.self, forKey: .tag) ?? "Custom"
        isBuiltIn = try c.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        voiceIsolation = try c.decodeIfPresent(Bool.self, forKey: .voiceIsolation) ?? false
        voiceIsolationStrength = try c.decodeIfPresent(Float.self, forKey: .voiceIsolationStrength) ?? 0.65
        dsp = try c.decode(DSPSettingsModel.self, forKey: .dsp)
        monitorTapMode = try c.decodeIfPresent(MonitorTapMode.self, forKey: .monitorTapMode)
    }
}

public enum SM7BPresets {
    public static let all: [VoicePreset] = [
        VoicePreset(
            id: "sm7b-broadcast",
            name: "SM7B Broadcast",
            tag: "Studio",
            voiceIsolation: false,
            voiceIsolationStrength: 0.55,
            dsp: DSPSettingsModel(
                bypassAll: false,
                inputGainDb: 5.0,
                phaseInvert: false,
                hpfEnabled: true,
                hpfFreqHz: 80.0,
                gateEnabled: true,
                gateThresholdDb: -45.0,
                gateRatio: 3.5,
                gateRangeDb: -24.0,
                gateAttackMs: 2.5,
                gateHoldMs: 120.0,
                gateReleaseMs: 180.0,
                eqEnabled: true,
                eqBands: [
                    EQBandModel(id: 0, name: "Chest",    enabled: true, type: .lowShelf,  freqHz: 110,  gainDb: 2.2,  q: 0.70),
                    EQBandModel(id: 1, name: "Mud Cut",  enabled: true, type: .peak,      freqHz: 270,  gainDb: -2.8, q: 1.25),
                    EQBandModel(id: 2, name: "Presence", enabled: true, type: .peak,      freqHz: 3600, gainDb: 3.2,  q: 1.00),
                    EQBandModel(id: 3, name: "Air",      enabled: true, type: .highShelf, freqHz: 9500, gainDb: 2.4,  q: 0.70)
                ],
                deesserEnabled: true,
                deesserFreqHz: 6800.0,
                deesserThresholdDb: -26.0,
                deesserMaxCutDb: 6.0,
                compEnabled: true,
                compThresholdDb: -18.0,
                compRatio: 3.2,
                compKneeDb: 6.0,
                compAttackMs: 8.0,
                compReleaseMs: 120.0,
                compMakeupDb: 4.5,
                limiterEnabled: true,
                limiterCeilingDb: -1.0,
                limiterReleaseMs: 75.0
            )
        ),
        VoicePreset(
            id: "sm7b-crisp-podcast",
            name: "SM7B Crisp Podcast",
            tag: "Clear",
            voiceIsolation: false,
            voiceIsolationStrength: 0.50,
            dsp: DSPSettingsModel(
                bypassAll: false,
                inputGainDb: 4.5,
                phaseInvert: false,
                hpfEnabled: true,
                hpfFreqHz: 88.0,
                gateEnabled: true,
                gateThresholdDb: -46.0,
                gateRatio: 3.0,
                gateRangeDb: -20.0,
                gateAttackMs: 3.0,
                gateHoldMs: 140.0,
                gateReleaseMs: 200.0,
                eqEnabled: true,
                eqBands: [
                    EQBandModel(id: 0, name: "Low",      enabled: true, type: .lowShelf,  freqHz: 100,   gainDb: 0.8,  q: 0.70),
                    EQBandModel(id: 1, name: "Box Cut",  enabled: true, type: .peak,      freqHz: 250,   gainDb: -3.5, q: 1.35),
                    EQBandModel(id: 2, name: "Clarity",  enabled: true, type: .peak,      freqHz: 4100,  gainDb: 3.8,  q: 0.95),
                    EQBandModel(id: 3, name: "Sheen",    enabled: true, type: .highShelf, freqHz: 10500, gainDb: 2.8,  q: 0.75)
                ],
                deesserEnabled: true,
                deesserFreqHz: 7200.0,
                deesserThresholdDb: -25.0,
                deesserMaxCutDb: 7.0,
                compEnabled: true,
                compThresholdDb: -17.0,
                compRatio: 2.8,
                compKneeDb: 8.0,
                compAttackMs: 10.0,
                compReleaseMs: 140.0,
                compMakeupDb: 3.5,
                limiterEnabled: true,
                limiterCeilingDb: -1.0,
                limiterReleaseMs: 80.0
            )
        ),
        VoicePreset(
            id: "sm7b-warm-radio",
            name: "SM7B Warm Radio",
            tag: "Thick",
            voiceIsolation: false,
            voiceIsolationStrength: 0.50,
            dsp: DSPSettingsModel(
                bypassAll: false,
                inputGainDb: 6.0,
                phaseInvert: false,
                hpfEnabled: true,
                hpfFreqHz: 70.0,
                gateEnabled: true,
                gateThresholdDb: -43.0,
                gateRatio: 4.0,
                gateRangeDb: -28.0,
                gateAttackMs: 2.0,
                gateHoldMs: 100.0,
                gateReleaseMs: 160.0,
                eqEnabled: true,
                eqBands: [
                    EQBandModel(id: 0, name: "Warmth",   enabled: true, type: .lowShelf,  freqHz: 105,  gainDb: 3.8,  q: 0.70),
                    EQBandModel(id: 1, name: "Clean",    enabled: true, type: .peak,      freqHz: 320,  gainDb: -2.2, q: 1.10),
                    EQBandModel(id: 2, name: "Presence", enabled: true, type: .peak,      freqHz: 3200, gainDb: 2.4,  q: 1.00),
                    EQBandModel(id: 3, name: "Air",      enabled: true, type: .highShelf, freqHz: 9000, gainDb: 1.8,  q: 0.70)
                ],
                deesserEnabled: true,
                deesserFreqHz: 6500.0,
                deesserThresholdDb: -27.0,
                deesserMaxCutDb: 6.0,
                compEnabled: true,
                compThresholdDb: -21.0,
                compRatio: 4.2,
                compKneeDb: 5.0,
                compAttackMs: 5.0,
                compReleaseMs: 95.0,
                compMakeupDb: 6.5,
                limiterEnabled: true,
                limiterCeilingDb: -0.8,
                limiterReleaseMs: 65.0
            )
        ),
        VoicePreset(
            id: "sm7b-late-night",
            name: "SM7B Late Night (ANE)",
            tag: "Neural",
            voiceIsolation: true,
            voiceIsolationStrength: 0.78,
            dsp: DSPSettingsModel(
                bypassAll: false,
                inputGainDb: 8.5,
                phaseInvert: false,
                hpfEnabled: true,
                hpfFreqHz: 90.0,
                gateEnabled: true,
                gateThresholdDb: -42.0,
                gateRatio: 5.0,
                gateRangeDb: -34.0,
                gateAttackMs: 2.0,
                gateHoldMs: 110.0,
                gateReleaseMs: 150.0,
                eqEnabled: true,
                eqBands: [
                    EQBandModel(id: 0, name: "Chest",    enabled: true, type: .lowShelf,  freqHz: 115,  gainDb: 1.8,  q: 0.70),
                    EQBandModel(id: 1, name: "Mud Cut",  enabled: true, type: .peak,      freqHz: 260,  gainDb: -3.0, q: 1.30),
                    EQBandModel(id: 2, name: "Presence", enabled: true, type: .peak,      freqHz: 3800, gainDb: 3.4,  q: 1.00),
                    EQBandModel(id: 3, name: "Air",      enabled: true, type: .highShelf, freqHz: 9800, gainDb: 2.2,  q: 0.70)
                ],
                deesserEnabled: true,
                deesserFreqHz: 6900.0,
                deesserThresholdDb: -26.0,
                deesserMaxCutDb: 7.0,
                compEnabled: true,
                compThresholdDb: -22.0,
                compRatio: 4.5,
                compKneeDb: 6.0,
                compAttackMs: 6.0,
                compReleaseMs: 110.0,
                compMakeupDb: 6.0,
                limiterEnabled: true,
                limiterCeilingDb: -1.0,
                limiterReleaseMs: 70.0
            )
        ),
        VoicePreset(
            id: "dbx-286s-clean",
            name: "dbx 286s Hardware Chain",
            tag: "Analog",
            voiceIsolation: false,
            voiceIsolationStrength: 0.45,
            dsp: DSPSettingsModel(
                bypassAll: false,
                inputGainDb: 0.0,
                phaseInvert: false,
                hpfEnabled: true,
                hpfFreqHz: 75.0,
                gateEnabled: false,
                gateThresholdDb: -50.0,
                gateRatio: 2.5,
                gateRangeDb: -18.0,
                gateAttackMs: 3.0,
                gateHoldMs: 120.0,
                gateReleaseMs: 180.0,
                eqEnabled: true,
                eqBands: [
                    EQBandModel(id: 0, name: "Low",      enabled: false, type: .lowShelf,  freqHz: 110,  gainDb: 0.0,  q: 0.70),
                    EQBandModel(id: 1, name: "Mud Cut",  enabled: true,  type: .peak,      freqHz: 280,  gainDb: -1.5, q: 1.20),
                    EQBandModel(id: 2, name: "Presence", enabled: false, type: .peak,      freqHz: 3500, gainDb: 0.0,  q: 1.00),
                    EQBandModel(id: 3, name: "Air",      enabled: true,  type: .highShelf, freqHz: 10000, gainDb: 1.2, q: 0.70)
                ],
                deesserEnabled: false,
                deesserFreqHz: 6800.0,
                deesserThresholdDb: -24.0,
                deesserMaxCutDb: 5.0,
                compEnabled: false,
                compThresholdDb: -14.0,
                compRatio: 2.0,
                compKneeDb: 6.0,
                compAttackMs: 10.0,
                compReleaseMs: 120.0,
                compMakeupDb: 0.0,
                limiterEnabled: true,
                limiterCeilingDb: -1.0,
                limiterReleaseMs: 80.0
            )
        ),
        VoicePreset(
            id: "raw-bypass",
            name: "Raw Bypass",
            tag: "A/B",
            voiceIsolation: false,
            voiceIsolationStrength: 0.0,
            dsp: DSPSettingsModel(
                bypassAll: true,
                inputGainDb: 0.0,
                phaseInvert: false,
                hpfEnabled: false,
                hpfFreqHz: 80.0,
                gateEnabled: false,
                eqEnabled: false,
                deesserEnabled: false,
                compEnabled: false,
                limiterEnabled: false
            )
        )
    ]

    public static func preset(named name: String) -> VoicePreset? {
        all.first { $0.name.caseInsensitiveCompare(name) == .orderedSame || $0.id == name }
    }
}
