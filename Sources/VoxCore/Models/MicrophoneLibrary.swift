import Foundation
import AppKit

public enum MicCategory: String, Codable, CaseIterable, Identifiable {
    case dynamic = "Dynamic"
    case condenser = "Condenser"
    case shotgun = "Shotgun"

    public var id: String { rawValue }
}

public enum MicConnection: String, Codable, CaseIterable, Identifiable {
    case xlr = "XLR"
    case usb = "USB"
    case usbAndXlr = "USB / XLR"

    public var id: String { rawValue }
}

public struct MicrophoneProfile: Codable, Identifiable, Equatable, Hashable {
    public let id: String
    public let brand: String
    public let model: String
    public let displayName: String
    public let category: MicCategory
    public let connection: MicConnection
    public let imageName: String
    public let tagline: String
    public let recommendedDSP: DSPSettingsModel
    public let recommendedVoiceIsolation: Bool
    public let recommendedVoiceIsolationStrength: Float
    public let usbMatchTokens: [String]

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    public func asPreset() -> VoicePreset {
        VoicePreset(
            id: "mic-\(id)",
            name: "\(displayName)",
            tag: category.rawValue,
            isBuiltIn: true,
            voiceIsolation: recommendedVoiceIsolation,
            voiceIsolationStrength: recommendedVoiceIsolationStrength,
            dsp: recommendedDSP
        )
    }
}

public struct AudioInterfaceMatch: Equatable {
    public let interfaceName: String
    public let brand: String
    public let matchTokens: [String]
    public let suggestedMicIDs: [String]
}

public enum HardwareDetectionResult: Equatable {
    case exactMic(MicrophoneProfile, deviceName: String)
    case xlrInterface(interfaceID: String?, interfaceName: String, brand: String, deviceName: String, suggestedMicIDs: [String])
    case generic(deviceName: String)

    public var summaryLabel: String {
        switch self {
        case .exactMic(let profile, _):
            return "Detected \(profile.displayName)"
        case .xlrInterface(_, let name, _, _, _):
            return "\(name) (XLR)"
        case .generic(let name):
            return name
        }
    }

    public var badgeText: String {
        switch self {
        case .exactMic: return "USB Auto-Detected"
        case .xlrInterface: return "XLR Interface"
        case .generic: return "Generic Input"
        }
    }

    public var interfaceProfile: AudioInterfaceProfile? {
        if case .xlrInterface(let id, _, _, _, _) = self {
            return InterfaceLibrary.profile(id: id)
        }
        return nil
    }

    public func toDictionary() -> [String: Any] {
        switch self {
        case .exactMic(let p, let dev):
            return [
                "kind": "exactMic",
                "deviceName": dev,
                "micId": p.id,
                "displayName": p.displayName,
                "category": p.category.rawValue,
                "connection": p.connection.rawValue
            ]
        case .xlrInterface(let ifaceID, let name, let brand, let dev, let suggested):
            var d: [String: Any] = [
                "kind": "xlrInterface",
                "deviceName": dev,
                "interfaceName": name,
                "brand": brand,
                "suggestedMicIds": suggested
            ]
            if let ifaceID = ifaceID {
                d["interfaceId"] = ifaceID
                if let profile = InterfaceLibrary.profile(id: ifaceID) {
                    d["imageName"] = profile.imageName
                    d["shortName"] = profile.shortName
                }
            }
            return d
        case .generic(let dev):
            return [
                "kind": "generic",
                "deviceName": dev
            ]
        }
    }
}

public enum MicrophoneLibrary {
    private static func makeDSP(
        gain: Float,
        hpf: Float,
        gateThresh: Float = -46,
        gateRange: Float = -24,
        lowFreq: Float = 110, lowGain: Float = 0,
        mudFreq: Float = 280, mudGain: Float = -2.0, mudQ: Float = 1.25,
        presFreq: Float = 3600, presGain: Float = 2.0, presQ: Float = 1.0,
        airFreq: Float = 10000, airGain: Float = 1.8,
        deessFreq: Float = 6800, deessThresh: Float = -26, deessCut: Float = 6.0,
        compThresh: Float = -18, compRatio: Float = 3.0, compMakeup: Float = 4.0,
        compAttack: Float = 8.0, compRelease: Float = 120.0,
        ceiling: Float = -1.0
    ) -> DSPSettingsModel {
        DSPSettingsModel(
            bypassAll: false,
            inputGainDb: gain,
            phaseInvert: false,
            hpfEnabled: true,
            hpfFreqHz: hpf,
            gateEnabled: true,
            gateThresholdDb: gateThresh,
            gateRatio: 3.2,
            gateRangeDb: gateRange,
            gateAttackMs: 2.5,
            gateHoldMs: 120.0,
            gateReleaseMs: 180.0,
            eqEnabled: true,
            eqBands: [
                EQBandModel(id: 0, name: "Low",      enabled: true, type: .lowShelf,  freqHz: lowFreq,  gainDb: lowGain,  q: 0.70),
                EQBandModel(id: 1, name: "Mud Cut",  enabled: true, type: .peak,      freqHz: mudFreq,  gainDb: mudGain,  q: mudQ),
                EQBandModel(id: 2, name: "Presence", enabled: true, type: .peak,      freqHz: presFreq, gainDb: presGain, q: presQ),
                EQBandModel(id: 3, name: "Air",      enabled: true, type: .highShelf, freqHz: airFreq,  gainDb: airGain,  q: 0.70)
            ],
            deesserEnabled: true,
            deesserFreqHz: deessFreq,
            deesserThresholdDb: deessThresh,
            deesserMaxCutDb: deessCut,
            compEnabled: true,
            compThresholdDb: compThresh,
            compRatio: compRatio,
            compKneeDb: 6.0,
            compAttackMs: compAttack,
            compReleaseMs: compRelease,
            compMakeupDb: compMakeup,
            limiterEnabled: true,
            limiterCeilingDb: ceiling,
            limiterReleaseMs: 75.0
        )
    }

    public static let all: [MicrophoneProfile] = [
        MicrophoneProfile(
            id: "shure-sm7b",
            brand: "Shure", model: "SM7B", displayName: "Shure SM7B",
            category: .dynamic, connection: .xlr, imageName: "shure-sm7b",
            tagline: "Broadcast legend · warm lows, needs presence lift & clean gain",
            recommendedDSP: makeDSP(gain: 5.0, hpf: 80, lowFreq: 110, lowGain: 2.0, mudFreq: 270, mudGain: -2.8, presFreq: 3600, presGain: 3.2, airFreq: 9500, airGain: 2.4, compThresh: -18, compRatio: 3.2, compMakeup: 4.5),
            recommendedVoiceIsolation: false, recommendedVoiceIsolationStrength: 0.55,
            usbMatchTokens: ["sm7b"]
        ),
        MicrophoneProfile(
            id: "shure-sm7db",
            brand: "Shure", model: "SM7dB", displayName: "Shure SM7dB",
            category: .dynamic, connection: .xlr, imageName: "shure-sm7db",
            tagline: "SM7B with built-in active preamp · lower trim, crisp top end",
            recommendedDSP: makeDSP(gain: 1.5, hpf: 80, lowFreq: 110, lowGain: 1.6, mudFreq: 275, mudGain: -2.6, presFreq: 3800, presGain: 2.8, airFreq: 10000, airGain: 2.0, compThresh: -18, compRatio: 3.0, compMakeup: 3.5),
            recommendedVoiceIsolation: false, recommendedVoiceIsolationStrength: 0.55,
            usbMatchTokens: ["sm7db"]
        ),
        MicrophoneProfile(
            id: "shure-mv7-plus",
            brand: "Shure", model: "MV7+", displayName: "Shure MV7+",
            category: .dynamic, connection: .usbAndXlr, imageName: "shure-mv7-plus",
            tagline: "Hybrid podcast workhorse · smooth upper mids, tamed sibilance",
            recommendedDSP: makeDSP(gain: 2.0, hpf: 85, lowFreq: 115, lowGain: 1.4, mudFreq: 290, mudGain: -2.2, presFreq: 3400, presGain: 1.8, airFreq: 9800, airGain: 1.6, deessFreq: 6600, deessCut: 6.5, compThresh: -19, compRatio: 3.0, compMakeup: 3.0),
            recommendedVoiceIsolation: false, recommendedVoiceIsolationStrength: 0.55,
            usbMatchTokens: ["mv7+", "mv7 plus", "shure mv7", "mv7"]
        ),
        MicrophoneProfile(
            id: "rode-podmic",
            brand: "RØDE", model: "PodMic", displayName: "RØDE PodMic",
            category: .dynamic, connection: .xlr, imageName: "rode-podmic",
            tagline: "Tight broadcast dynamic · warm up 120 Hz & soften 4 kHz bite",
            recommendedDSP: makeDSP(gain: 5.5, hpf: 80, lowFreq: 120, lowGain: 2.8, mudFreq: 350, mudGain: -2.0, presFreq: 4200, presGain: -1.2, airFreq: 10500, airGain: 1.4, deessFreq: 6400, deessCut: 7.0, compThresh: -19, compRatio: 3.4, compMakeup: 4.5),
            recommendedVoiceIsolation: false, recommendedVoiceIsolationStrength: 0.55,
            usbMatchTokens: []
        ),
        MicrophoneProfile(
            id: "rode-podmic-usb",
            brand: "RØDE", model: "PodMic USB", displayName: "RØDE PodMic USB",
            category: .dynamic, connection: .usbAndXlr, imageName: "rode-podmic-usb",
            tagline: "USB/XLR PodMic · fuller foam top, balanced radio punch",
            recommendedDSP: makeDSP(gain: 2.0, hpf: 82, lowFreq: 118, lowGain: 2.2, mudFreq: 330, mudGain: -2.4, presFreq: 3800, presGain: 0.8, airFreq: 10200, airGain: 1.6, deessFreq: 6500, deessCut: 6.5, compThresh: -18, compRatio: 3.0, compMakeup: 3.5),
            recommendedVoiceIsolation: false, recommendedVoiceIsolationStrength: 0.55,
            usbMatchTokens: ["podmic usb", "podmic"]
        ),
        MicrophoneProfile(
            id: "rode-nt1-gen5",
            brand: "RØDE", model: "NT1 5th Gen", displayName: "RØDE NT1 5th Gen",
            category: .condenser, connection: .usbAndXlr, imageName: "rode-nt1-gen5",
            tagline: "Ultra-low-noise condenser · tighten gate & gentle top-end polish",
            recommendedDSP: makeDSP(gain: 0.5, hpf: 85, gateThresh: -44, gateRange: -28, lowFreq: 105, lowGain: 0.8, mudFreq: 260, mudGain: -2.4, presFreq: 3200, presGain: 0.6, airFreq: 11000, airGain: 0.4, deessFreq: 7200, deessCut: 7.5, compThresh: -17, compRatio: 2.6, compMakeup: 2.5),
            recommendedVoiceIsolation: true, recommendedVoiceIsolationStrength: 0.55,
            usbMatchTokens: ["nt1 5th", "nt1 gen 5", "rode nt1"]
        ),
        MicrophoneProfile(
            id: "rode-nt-usb-plus",
            brand: "RØDE", model: "NT-USB+", displayName: "RØDE NT-USB+",
            category: .condenser, connection: .usb, imageName: "rode-nt-usb-plus",
            tagline: "Crisp desktop condenser · room gate + light sibilance control",
            recommendedDSP: makeDSP(gain: 0.5, hpf: 90, gateThresh: -43, gateRange: -28, lowFreq: 110, lowGain: 1.0, mudFreq: 290, mudGain: -2.6, presFreq: 3500, presGain: 0.4, airFreq: 11000, airGain: 0.2, deessFreq: 7000, deessCut: 7.5, compThresh: -18, compRatio: 2.8, compMakeup: 2.8),
            recommendedVoiceIsolation: true, recommendedVoiceIsolationStrength: 0.60,
            usbMatchTokens: ["nt-usb+", "nt-usb", "nt usb"]
        ),
        MicrophoneProfile(
            id: "elgato-wave-3",
            brand: "Elgato", model: "Wave:3", displayName: "Elgato Wave:3",
            category: .condenser, connection: .usb, imageName: "elgato-wave-3",
            tagline: "Creator condenser · tame brightness & add low-end body",
            recommendedDSP: makeDSP(gain: 1.0, hpf: 85, gateThresh: -44, gateRange: -26, lowFreq: 115, lowGain: 2.2, mudFreq: 310, mudGain: -2.5, presFreq: 4200, presGain: -0.6, airFreq: 10000, airGain: -0.8, deessFreq: 6900, deessCut: 7.5, compThresh: -18, compRatio: 3.0, compMakeup: 3.0),
            recommendedVoiceIsolation: true, recommendedVoiceIsolationStrength: 0.55,
            usbMatchTokens: ["wave:3", "wave 3", "elgato wave"]
        ),
        MicrophoneProfile(
            id: "elgato-wave-dx",
            brand: "Elgato", model: "Wave DX", displayName: "Elgato Wave DX",
            category: .dynamic, connection: .xlr, imageName: "elgato-wave-dx",
            tagline: "Clean natural dynamic · gentle warmth & clear presence boost",
            recommendedDSP: makeDSP(gain: 4.0, hpf: 80, lowFreq: 115, lowGain: 1.8, mudFreq: 280, mudGain: -2.2, presFreq: 3500, presGain: 2.2, airFreq: 9800, airGain: 2.0, compThresh: -18, compRatio: 3.0, compMakeup: 4.0),
            recommendedVoiceIsolation: false, recommendedVoiceIsolationStrength: 0.55,
            usbMatchTokens: ["wave dx"]
        ),
        MicrophoneProfile(
            id: "blue-yeti",
            brand: "Blue", model: "Yeti", displayName: "Blue Yeti",
            category: .condenser, connection: .usb, imageName: "blue-yeti",
            tagline: "Classic USB condenser · strong gate & notch harsh desk resonance",
            recommendedDSP: makeDSP(gain: 0.0, hpf: 95, gateThresh: -42, gateRange: -30, lowFreq: 115, lowGain: 1.2, mudFreq: 340, mudGain: -3.2, presFreq: 3600, presGain: 1.2, airFreq: 10200, airGain: 0.5, deessFreq: 6800, deessCut: 7.5, compThresh: -18, compRatio: 3.0, compMakeup: 3.0),
            recommendedVoiceIsolation: true, recommendedVoiceIsolationStrength: 0.65,
            usbMatchTokens: ["yeti stereo", "blue yeti", "yeti classic", "yeti microphone"]
        ),
        MicrophoneProfile(
            id: "blue-yeti-gx",
            brand: "Blue", model: "Yeti GX", displayName: "Blue Yeti GX",
            category: .dynamic, connection: .usb, imageName: "blue-yeti-gx",
            tagline: "Supercardioid gaming dynamic · punchy voice & tight noise floor",
            recommendedDSP: makeDSP(gain: 2.0, hpf: 85, gateThresh: -45, lowFreq: 110, lowGain: 1.8, mudFreq: 290, mudGain: -2.4, presFreq: 3800, presGain: 1.8, airFreq: 10000, airGain: 1.6, deessFreq: 6700, deessCut: 6.5, compThresh: -18, compRatio: 3.2, compMakeup: 3.5),
            recommendedVoiceIsolation: false, recommendedVoiceIsolationStrength: 0.55,
            usbMatchTokens: ["yeti gx"]
        ),
        MicrophoneProfile(
            id: "at-2020",
            brand: "Audio-Technica", model: "AT2020", displayName: "Audio-Technica AT2020",
            category: .condenser, connection: .xlr, imageName: "at-2020",
            tagline: "Crisp studio condenser · add chest warmth & calm upper harshness",
            recommendedDSP: makeDSP(gain: 1.0, hpf: 85, gateThresh: -44, gateRange: -28, lowFreq: 120, lowGain: 2.0, mudFreq: 300, mudGain: -2.0, presFreq: 4800, presGain: -1.4, airFreq: 11000, airGain: 0.4, deessFreq: 7200, deessCut: 7.5, compThresh: -17, compRatio: 2.8, compMakeup: 3.0),
            recommendedVoiceIsolation: true, recommendedVoiceIsolationStrength: 0.55,
            usbMatchTokens: ["at2020"]
        ),
        MicrophoneProfile(
            id: "at-2040",
            brand: "Audio-Technica", model: "AT2040", displayName: "Audio-Technica AT2040",
            category: .dynamic, connection: .xlr, imageName: "at-2040",
            tagline: "Hypercardioid podcast dynamic · sculpt boxy low-mids & lift air",
            recommendedDSP: makeDSP(gain: 4.5, hpf: 85, lowFreq: 110, lowGain: 1.4, mudFreq: 270, mudGain: -3.2, presFreq: 3800, presGain: 2.8, airFreq: 10000, airGain: 2.6, compThresh: -18, compRatio: 3.2, compMakeup: 4.0),
            recommendedVoiceIsolation: false, recommendedVoiceIsolationStrength: 0.50,
            usbMatchTokens: ["at2040"]
        ),
        MicrophoneProfile(
            id: "ev-re20",
            brand: "Electro-Voice", model: "RE20", displayName: "Electro-Voice RE20",
            category: .dynamic, connection: .xlr, imageName: "ev-re20",
            tagline: "Zero proximity effect · gentle low shelf & silky broadcast compression",
            recommendedDSP: makeDSP(gain: 4.5, hpf: 75, lowFreq: 105, lowGain: 2.4, mudFreq: 300, mudGain: -1.8, presFreq: 3400, presGain: 2.0, airFreq: 9800, airGain: 2.2, compThresh: -19, compRatio: 3.2, compMakeup: 4.2),
            recommendedVoiceIsolation: false, recommendedVoiceIsolationStrength: 0.50,
            usbMatchTokens: ["re20"]
        ),
        MicrophoneProfile(
            id: "sennheiser-mkh416",
            brand: "Sennheiser", model: "MKH 416", displayName: "Sennheiser MKH 416",
            category: .shotgun, connection: .xlr, imageName: "sennheiser-mkh416",
            tagline: "Cinema overhead shotgun · warm low-mids & smooth sibilance",
            recommendedDSP: makeDSP(gain: 1.5, hpf: 85, gateThresh: -47, lowFreq: 120, lowGain: 2.0, mudFreq: 320, mudGain: -1.6, presFreq: 3600, presGain: -0.6, airFreq: 10500, airGain: 0.8, deessFreq: 6900, deessCut: 6.5, compThresh: -18, compRatio: 2.8, compMakeup: 3.0),
            recommendedVoiceIsolation: false, recommendedVoiceIsolationStrength: 0.50,
            usbMatchTokens: ["mkh 416", "mkh416"]
        ),
        MicrophoneProfile(
            id: "earthworks-ethos",
            brand: "Earthworks", model: "Ethos", displayName: "Earthworks Ethos",
            category: .condenser, connection: .xlr, imageName: "earthworks-ethos",
            tagline: "Fast broadcast condenser · minimal EQ, ultra-transparent dynamics",
            recommendedDSP: makeDSP(gain: 1.5, hpf: 80, gateThresh: -46, lowFreq: 110, lowGain: 0.8, mudFreq: 280, mudGain: -1.5, presFreq: 3500, presGain: 0.6, airFreq: 11000, airGain: 0.8, deessFreq: 7200, deessCut: 5.5, compThresh: -17, compRatio: 2.5, compMakeup: 2.5),
            recommendedVoiceIsolation: false, recommendedVoiceIsolationStrength: 0.50,
            usbMatchTokens: ["ethos"]
        ),
        MicrophoneProfile(
            id: "fifine-k688",
            brand: "Fifine", model: "K688", displayName: "Fifine K688",
            category: .dynamic, connection: .usbAndXlr, imageName: "fifine-k688",
            tagline: "Budget dynamic champ · de-mud 260 Hz & crisp speech clarity",
            recommendedDSP: makeDSP(gain: 2.5, hpf: 88, lowFreq: 112, lowGain: 1.5, mudFreq: 260, mudGain: -3.4, presFreq: 3900, presGain: 2.8, airFreq: 9800, airGain: 2.2, deessFreq: 6700, deessCut: 6.5, compThresh: -18, compRatio: 3.2, compMakeup: 3.5),
            recommendedVoiceIsolation: false, recommendedVoiceIsolationStrength: 0.55,
            usbMatchTokens: ["fifine", "k688"]
        ),
        MicrophoneProfile(
            id: "hyperx-quadcast-2",
            brand: "HyperX", model: "QuadCast 2", displayName: "HyperX QuadCast 2",
            category: .condenser, connection: .usb, imageName: "hyperx-quadcast-2",
            tagline: "Creator USB condenser · notch room mud & tame high sibilance",
            recommendedDSP: makeDSP(gain: 0.5, hpf: 92, gateThresh: -42, gateRange: -30, lowFreq: 115, lowGain: 1.4, mudFreq: 320, mudGain: -3.0, presFreq: 3800, presGain: 0.8, airFreq: 10500, airGain: 0.2, deessFreq: 7000, deessCut: 7.5, compThresh: -18, compRatio: 3.0, compMakeup: 3.0),
            recommendedVoiceIsolation: true, recommendedVoiceIsolationStrength: 0.65,
            usbMatchTokens: ["quadcast", "hyperx"]
        ),
        MicrophoneProfile(
            id: "neumann-tlm103",
            brand: "Neumann", model: "TLM 103", displayName: "Neumann TLM 103",
            category: .condenser, connection: .xlr, imageName: "neumann-tlm103",
            tagline: "Studio flagship condenser · silky sheen, delicate de-esser & gentle comp",
            recommendedDSP: makeDSP(gain: 0.5, hpf: 80, gateThresh: -45, gateRange: -26, lowFreq: 108, lowGain: 1.2, mudFreq: 270, mudGain: -1.8, presFreq: 3200, presGain: -0.4, airFreq: 11500, airGain: -0.4, deessFreq: 7300, deessCut: 7.0, compThresh: -17, compRatio: 2.5, compMakeup: 2.4),
            recommendedVoiceIsolation: true, recommendedVoiceIsolationStrength: 0.50,
            usbMatchTokens: ["tlm 103", "tlm103"]
        ),
        MicrophoneProfile(
            id: "lewitt-lct440-pure",
            brand: "Lewitt", model: "LCT 440 Pure", displayName: "Lewitt LCT 440 Pure",
            category: .condenser, connection: .xlr, imageName: "lewitt-lct440-pure",
            tagline: "Bright modern condenser · add body & smooth top sparkle",
            recommendedDSP: makeDSP(gain: 0.5, hpf: 85, gateThresh: -44, gateRange: -28, lowFreq: 115, lowGain: 2.0, mudFreq: 280, mudGain: -2.0, presFreq: 4200, presGain: -1.0, airFreq: 11500, airGain: -0.8, deessFreq: 7400, deessCut: 8.0, compThresh: -17, compRatio: 2.6, compMakeup: 2.6),
            recommendedVoiceIsolation: true, recommendedVoiceIsolationStrength: 0.55,
            usbMatchTokens: ["lct 440", "lct440", "lewitt"]
        )
    ]

    public static let interfaces: [AudioInterfaceMatch] = [
        AudioInterfaceMatch(interfaceName: "Focusrite Scarlett", brand: "Focusrite", matchTokens: ["scarlett", "focusrite"], suggestedMicIDs: ["shure-sm7b", "shure-sm7db", "rode-podmic", "ev-re20", "neumann-tlm103"]),
        AudioInterfaceMatch(interfaceName: "Focusrite Vocaster", brand: "Focusrite", matchTokens: ["vocaster"], suggestedMicIDs: ["shure-sm7b", "rode-podmic", "at-2040", "elgato-wave-dx"]),
        AudioInterfaceMatch(interfaceName: "Elgato Wave XLR", brand: "Elgato", matchTokens: ["wave xlr", "wave link"], suggestedMicIDs: ["elgato-wave-dx", "shure-sm7b", "rode-podmic", "shure-mv7-plus"]),
        AudioInterfaceMatch(interfaceName: "RØDECaster", brand: "RØDE", matchTokens: ["rodecaster", "rødecaster", "rode caster"], suggestedMicIDs: ["rode-podmic", "rode-podmic-usb", "shure-sm7b", "rode-nt1-gen5"]),
        AudioInterfaceMatch(interfaceName: "Audient iD / EVO", brand: "Audient", matchTokens: ["audient", "evo 4", "evo 8", "id4", "id14", "id24"], suggestedMicIDs: ["neumann-tlm103", "lewitt-lct440-pure", "shure-sm7b", "at-2020"]),
        AudioInterfaceMatch(interfaceName: "UA Volt / Apollo", brand: "Universal Audio", matchTokens: ["volt ", "apollo", "universal audio", "ua "], suggestedMicIDs: ["shure-sm7b", "neumann-tlm103", "ev-re20", "sennheiser-mkh416"]),
        AudioInterfaceMatch(interfaceName: "SSL 2 / 2+", brand: "Solid State Logic", matchTokens: ["ssl 2", "solid state logic"], suggestedMicIDs: ["shure-sm7b", "neumann-tlm103", "rode-nt1-gen5"]),
        AudioInterfaceMatch(interfaceName: "MOTU M Series", brand: "MOTU", matchTokens: ["motu", "m2", "m4"], suggestedMicIDs: ["shure-sm7b", "rode-nt1-gen5", "at-2020"]),
        AudioInterfaceMatch(interfaceName: "GoXLR", brand: "TC-Helicon", matchTokens: ["goxlr", "tc-helicon"], suggestedMicIDs: ["shure-sm7b", "rode-podmic", "ev-re20"]),
        AudioInterfaceMatch(interfaceName: "Shure MVX2U", brand: "Shure", matchTokens: ["mvx2u"], suggestedMicIDs: ["shure-sm7b", "shure-sm7db", "shure-mv7-plus"])
    ]

    public static func profile(id: String?) -> MicrophoneProfile? {
        guard let id = id, !id.isEmpty else { return nil }
        return all.first { $0.id == id }
    }

    public static func search(_ query: String, category: MicCategory? = nil, connection: MicConnection? = nil) -> [MicrophoneProfile] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return all.filter { p in
            if let cat = category, p.category != cat { return false }
            if let conn = connection {
                if conn == .usb && p.connection == .xlr { return false }
                if conn == .xlr && p.connection == .usb { return false }
                if conn == .usbAndXlr && p.connection != .usbAndXlr { return false }
            }
            if q.isEmpty { return true }
            return p.displayName.lowercased().contains(q)
                || p.brand.lowercased().contains(q)
                || p.model.lowercased().contains(q)
                || p.tagline.lowercased().contains(q)
                || p.category.rawValue.lowercased().contains(q)
        }
    }

    public static func detect(
        deviceName: String,
        manufacturer: String = "",
        uid: String = "",
        modelUID: String = "",
        usbVendorID: UInt16? = nil,
        usbProductID: UInt16? = nil
    ) -> HardwareDetectionResult {
        let haystack = "\(deviceName) \(manufacturer) \(uid) \(modelUID)".lowercased()

        // 1. Check exact USB/named microphone matches first (longest tokens first so "podmic usb" beats "podmic")
        let tokenPairs: [(String, MicrophoneProfile)] = all.flatMap { p in
            p.usbMatchTokens.map { ($0.lowercased(), p) }
        }.sorted { $0.0.count > $1.0.count }

        for (token, profile) in tokenPairs {
            if haystack.contains(token) {
                return .exactMic(profile, deviceName: deviceName)
            }
        }

        // 2. Check the 20-model InterfaceLibrary first for exact profile + transparent cutout matching
        if let profile = InterfaceLibrary.detect(
            deviceName: deviceName,
            manufacturer: manufacturer,
            uid: uid,
            modelUID: modelUID,
            usbVendorID: usbVendorID,
            usbProductID: usbProductID
        ) {
            return .xlrInterface(
                interfaceID: profile.id,
                interfaceName: profile.displayName,
                brand: profile.brand,
                deviceName: deviceName,
                suggestedMicIDs: profile.suggestedMicIDs
            )
        }

        // 3. Fallback generic XLR interfaces not in the 20-image gallery (e.g. GoXLR)
        for iface in interfaces {
            if iface.matchTokens.contains(where: { haystack.contains($0) }) {
                return .xlrInterface(
                    interfaceID: nil,
                    interfaceName: iface.interfaceName,
                    brand: iface.brand,
                    deviceName: deviceName,
                    suggestedMicIDs: iface.suggestedMicIDs
                )
            }
        }

        return .generic(deviceName: deviceName)
    }
}

public enum MicImageLoader {
    private static let cache = NSCache<NSString, NSImage>()

    public static func imageURL(forImageName name: String) -> URL? {
        for ext in ["png", "jpg"] {
            if let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Mics") {
                return url
            }
            if let resURL = Bundle.main.resourceURL {
                let candidates = [
                    resURL.appendingPathComponent("VoxCore_VoxCoreCore.bundle/Contents/Resources/Mics/\(name).\(ext)"),
                    resURL.appendingPathComponent("VoxCore_VoxCoreCore.bundle/Mics/\(name).\(ext)"),
                    resURL.appendingPathComponent("Mics/\(name).\(ext)")
                ]
                for url in candidates where FileManager.default.fileExists(atPath: url.path) {
                    return url
                }
            }
        }
        return nil
    }

    public static func image(forImageName name: String) -> NSImage? {
        if let cached = cache.object(forKey: name as NSString) {
            return cached
        }
        guard let url = imageURL(forImageName: name),
              let img = NSImage(contentsOf: url) else {
            return nil
        }
        cache.setObject(img, forKey: name as NSString)
        return img
    }
}
