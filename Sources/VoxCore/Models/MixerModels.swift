import Foundation
import CVoxDSP

public enum MonitorTapMode: String, Codable, CaseIterable, Identifiable {
    case raw = "raw"
    case dspOnly = "dspOnly"
    case lowLatencyPlugins = "lowLatencyPlugins"
    case full = "full"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .raw:               return "Raw"
        case .dspOnly:           return "DSP Only"
        case .lowLatencyPlugins: return "≤5ms FX"
        case .full:              return "Full Chain"
        }
    }

    public var shortLabel: String {
        switch self {
        case .raw:               return "RAW"
        case .dspOnly:           return "DSP"
        case .lowLatencyPlugins: return "≤5m"
        case .full:              return "FULL"
        }
    }

    public var detail: String {
        switch self {
        case .raw:               return "Pre-DSP straight from interface (~2ms)"
        case .dspOnly:           return "C11 DSP only, skips all plugins (~4ms)"
        case .lowLatencyPlugins: return "C11 DSP + plugins ≤5ms (skips ANE 76ms)"
        case .full:              return "Full chain including Voice Isolation"
        }
    }
}

public enum BusID: String, Codable, CaseIterable, Identifiable {
    case monitor
    case stream
    case micFX

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .monitor: return "Monitor"
        case .stream:  return "Stream"
        case .micFX:   return "MicFX"
        }
    }
    public var shortLabel: String {
        switch self {
        case .monitor: return "MON"
        case .stream:  return "STR"
        case .micFX:   return "MFX"
        }
    }
}

public enum HardwareInputMode: String, Codable, CaseIterable, Identifiable {
    case monoCh1 = "Ch 1 (Mono → Center)"
    case monoCh2 = "Ch 2 (Mono → Center)"
    case monoCh3 = "Ch 3 (Rear Line / dbx)"
    case monoCh4 = "Ch 4 (Rear Line)"
    case stereo12 = "Ch 1+2 (Stereo)"
    case stereo34 = "Ch 3+4 (Stereo)"

    public var id: String { rawValue }
    public var shortName: String {
        switch self {
        case .monoCh1: return "IN 1"
        case .monoCh2: return "IN 2"
        case .monoCh3: return "IN 3"
        case .monoCh4: return "IN 4"
        case .stereo12: return "1-2"
        case .stereo34: return "3-4"
        }
    }
}

public enum ChannelKind: Codable, Equatable {
    case hardwareInput(deviceUID: String, inputMode: HardwareInputMode)
    case appTap(bundleID: String, appName: String)

    public var isHardware: Bool {
        if case .hardwareInput = self { return true }
        return false
    }
}

public enum EQBandTypeModel: Int, Codable {
    case lowShelf = 0
    case peak = 1
    case highShelf = 2

    public var label: String {
        switch self {
        case .lowShelf: return "Low Shelf"
        case .peak: return "Bell"
        case .highShelf: return "High Shelf"
        }
    }
}

public struct EQBandModel: Codable, Equatable, Identifiable {
    public var id: Int
    public var name: String
    public var enabled: Bool
    public var type: EQBandTypeModel
    public var freqHz: Float
    public var gainDb: Float
    public var q: Float
}

public struct DSPSettingsModel: Codable, Equatable {
    public var bypassAll: Bool = false
    public var inputGainDb: Float = 4.0
    public var phaseInvert: Bool = false

    public var hpfEnabled: Bool = true
    public var hpfFreqHz: Float = 80.0

    public var gateEnabled: Bool = true
    public var gateThresholdDb: Float = -44.0
    public var gateRatio: Float = 3.5
    public var gateRangeDb: Float = -24.0
    public var gateAttackMs: Float = 3.0
    public var gateHoldMs: Float = 120.0
    public var gateReleaseMs: Float = 180.0

    public var eqEnabled: Bool = true
    public var eqBands: [EQBandModel] = [
        EQBandModel(id: 0, name: "Low",      enabled: true, type: .lowShelf,  freqHz: 110,  gainDb: 2.0,  q: 0.70),
        EQBandModel(id: 1, name: "Mud Cut",  enabled: true, type: .peak,      freqHz: 280,  gainDb: -2.5, q: 1.20),
        EQBandModel(id: 2, name: "Presence", enabled: true, type: .peak,      freqHz: 3600, gainDb: 3.0,  q: 1.00),
        EQBandModel(id: 3, name: "Air",      enabled: true, type: .highShelf, freqHz: 9500, gainDb: 2.2,  q: 0.70)
    ]

    public var deesserEnabled: Bool = true
    public var deesserFreqHz: Float = 6800.0
    public var deesserThresholdDb: Float = -26.0
    public var deesserMaxCutDb: Float = 6.0

    public var compEnabled: Bool = true
    public var compThresholdDb: Float = -18.0
    public var compRatio: Float = 3.2
    public var compKneeDb: Float = 6.0
    public var compAttackMs: Float = 8.0
    public var compReleaseMs: Float = 120.0
    public var compMakeupDb: Float = 4.0

    public var limiterEnabled: Bool = true
    public var limiterCeilingDb: Float = -1.0
    public var limiterReleaseMs: Float = 80.0

    public func toCParams() -> VoxDSPParams {
        var p = vox_dsp_default_params()
        p.bypass_all = bypassAll
        p.input_gain_db = inputGainDb
        p.phase_invert = phaseInvert

        p.hpf_enabled = hpfEnabled
        p.hpf_freq_hz = hpfFreqHz

        p.gate_enabled = gateEnabled
        p.gate_threshold_db = gateThresholdDb
        p.gate_ratio = gateRatio
        p.gate_range_db = gateRangeDb
        p.gate_attack_ms = gateAttackMs
        p.gate_hold_ms = gateHoldMs
        p.gate_release_ms = gateReleaseMs

        p.eq_enabled = eqEnabled
        if eqBands.count >= 4 {
            p.eq.0 = VoxEQBandParams(enabled: eqBands[0].enabled, type: VoxEQBandType(rawValue: UInt32(eqBands[0].type.rawValue)), freq_hz: eqBands[0].freqHz, gain_db: eqBands[0].gainDb, q: eqBands[0].q)
            p.eq.1 = VoxEQBandParams(enabled: eqBands[1].enabled, type: VoxEQBandType(rawValue: UInt32(eqBands[1].type.rawValue)), freq_hz: eqBands[1].freqHz, gain_db: eqBands[1].gainDb, q: eqBands[1].q)
            p.eq.2 = VoxEQBandParams(enabled: eqBands[2].enabled, type: VoxEQBandType(rawValue: UInt32(eqBands[2].type.rawValue)), freq_hz: eqBands[2].freqHz, gain_db: eqBands[2].gainDb, q: eqBands[2].q)
            p.eq.3 = VoxEQBandParams(enabled: eqBands[3].enabled, type: VoxEQBandType(rawValue: UInt32(eqBands[3].type.rawValue)), freq_hz: eqBands[3].freqHz, gain_db: eqBands[3].gainDb, q: eqBands[3].q)
        }

        p.deesser_enabled = deesserEnabled
        p.deesser_freq_hz = deesserFreqHz
        p.deesser_threshold_db = deesserThresholdDb
        p.deesser_max_cut_db = deesserMaxCutDb

        p.comp_enabled = compEnabled
        p.comp_threshold_db = compThresholdDb
        p.comp_ratio = compRatio
        p.comp_knee_db = compKneeDb
        p.comp_attack_ms = compAttackMs
        p.comp_release_ms = compReleaseMs
        p.comp_makeup_db = compMakeupDb

        p.limiter_enabled = limiterEnabled
        p.limiter_ceiling_db = limiterCeilingDb
        p.limiter_release_ms = limiterReleaseMs
        return p
    }
}

public enum PluginFormat: String, Codable {
    case audioUnit = "AU"
    case vst3 = "VST3"
}

public struct AvailablePlugin: Codable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var vendor: String
    public var format: PluginFormat
    // AU metadata
    public var componentType: UInt32?
    public var componentSubType: UInt32?
    public var componentManufacturer: UInt32?
    // VST3 metadata
    public var vst3BundlePath: String?
    public var vst3ClassIDHex: String?

    public var isElgato: Bool {
        vendor.localizedCaseInsensitiveContains("elgato") || name.localizedCaseInsensitiveContains("elgato")
    }
    public var isApple: Bool {
        vendor.localizedCaseInsensitiveContains("apple")
    }
}

public struct FXSlotModel: Codable, Identifiable, Equatable {
    public var id: String = UUID().uuidString
    public var plugin: AvailablePlugin
    public var bypassed: Bool = false
    public var stateBase64: String? = nil
}

public struct ChannelModel: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var kind: ChannelKind
    public var sfSymbol: String
    public var accentHex: String

    // Per-bus volumes (0.0 ... 1.5, 1.0 = 0 dB unity)
    public var monitorVolume: Float = 1.0
    public var streamVolume: Float = 1.0
    public var micFXVolume: Float = 0.0
    public var linkMonitorStream: Bool = true

    public var mutedMonitor: Bool = false
    public var mutedStream: Bool = false
    public var mutedMicFX: Bool = false
    public var solo: Bool = false
    public var monitorTapMode: MonitorTapMode = .dspOnly

    // Apple Neural Engine Voice Isolation (AUSoundIsolation)
    public var voiceIsolationEnabled: Bool = false
    public var voiceIsolationStrength: Float = 0.65

    public var dsp: DSPSettingsModel = DSPSettingsModel()
    public var fxSlots: [FXSlotModel] = []

    public init(
        id: String,
        name: String,
        kind: ChannelKind,
        sfSymbol: String,
        accentHex: String
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.sfSymbol = sfSymbol
        self.accentHex = accentHex
        self.monitorTapMode = kind.isHardware ? .dspOnly : .full
    }

    enum CodingKeys: String, CodingKey {
        case id, name, kind, sfSymbol, accentHex
        case monitorVolume, streamVolume, micFXVolume, linkMonitorStream
        case mutedMonitor, mutedStream, mutedMicFX, solo, monitorTapMode
        case voiceIsolationEnabled, voiceIsolationStrength
        case dsp, fxSlots
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(ChannelKind.self, forKey: .kind)
        sfSymbol = try c.decode(String.self, forKey: .sfSymbol)
        accentHex = try c.decode(String.self, forKey: .accentHex)
        monitorVolume = try c.decodeIfPresent(Float.self, forKey: .monitorVolume) ?? 1.0
        streamVolume = try c.decodeIfPresent(Float.self, forKey: .streamVolume) ?? 1.0
        micFXVolume = try c.decodeIfPresent(Float.self, forKey: .micFXVolume) ?? 0.0
        linkMonitorStream = try c.decodeIfPresent(Bool.self, forKey: .linkMonitorStream) ?? false
        mutedMonitor = try c.decodeIfPresent(Bool.self, forKey: .mutedMonitor) ?? false
        mutedStream = try c.decodeIfPresent(Bool.self, forKey: .mutedStream) ?? false
        mutedMicFX = try c.decodeIfPresent(Bool.self, forKey: .mutedMicFX) ?? false
        solo = try c.decodeIfPresent(Bool.self, forKey: .solo) ?? false
        monitorTapMode = try c.decodeIfPresent(MonitorTapMode.self, forKey: .monitorTapMode) ?? (kind.isHardware ? .dspOnly : .full)
        voiceIsolationEnabled = try c.decodeIfPresent(Bool.self, forKey: .voiceIsolationEnabled) ?? false
        voiceIsolationStrength = try c.decodeIfPresent(Float.self, forKey: .voiceIsolationStrength) ?? 0.65
        dsp = try c.decodeIfPresent(DSPSettingsModel.self, forKey: .dsp) ?? DSPSettingsModel()
        fxSlots = try c.decodeIfPresent([FXSlotModel].self, forKey: .fxSlots) ?? []
    }

    public static func linearToDb(_ v: Float) -> Float {
        v <= 0.0001 ? -96.0 : 20.0 * log10f(v)
    }

    public static func dbToLinear(_ db: Float) -> Float {
        if db <= -60.0 { return 0.0 }
        return max(0.0, min(1.5, powf(10.0, db / 20.0)))
    }

    public func gainDb(for bus: BusID) -> Float {
        Self.linearToDb(volume(for: bus))
    }

    public mutating func setGainDb(_ db: Float, for bus: BusID) {
        setVolume(Self.dbToLinear(db), for: bus)
    }

    public func volume(for bus: BusID) -> Float {
        switch bus {
        case .monitor: return monitorVolume
        case .stream:  return streamVolume
        case .micFX:   return micFXVolume
        }
    }

    public mutating func setVolume(_ value: Float, for bus: BusID) {
        let clamped = max(0.0, min(1.5, value))
        switch bus {
        case .monitor:
            monitorVolume = clamped
            if linkMonitorStream { streamVolume = clamped }
        case .stream:
            streamVolume = clamped
            if linkMonitorStream { monitorVolume = clamped }
        case .micFX:
            micFXVolume = clamped
        }
    }

    public func isMuted(for bus: BusID) -> Bool {
        switch bus {
        case .monitor: return mutedMonitor
        case .stream:  return mutedStream
        case .micFX:   return mutedMicFX
        }
    }

    public mutating func setMuted(_ muted: Bool, for bus: BusID) {
        switch bus {
        case .monitor: mutedMonitor = muted
        case .stream:  mutedStream = muted
        case .micFX:   mutedMicFX = muted
        }
    }
}

public struct MeterData: Equatable {
    public var inputPeakL: Float = -96
    public var inputPeakR: Float = -96
    public var outputPeakL: Float = -96
    public var outputPeakR: Float = -96
    public var rmsL: Float = -96
    public var rmsR: Float = -96
    public var lufs: Float = -70
    public var gateGR: Float = 0
    public var deesserGR: Float = 0
    public var compGR: Float = 0
    public var limiterGR: Float = 0
    public var clipped: Bool = false
    public var spectrum: [Float] = Array(repeating: -96, count: Int(VOX_SPECTRUM_BINS))

    public static func fromC(_ s: VoxMeterSnapshot) -> MeterData {
        var m = MeterData()
        m.inputPeakL = s.input_peak_l_db
        m.inputPeakR = s.input_peak_r_db
        m.outputPeakL = s.output_peak_l_db
        m.outputPeakR = s.output_peak_r_db
        m.rmsL = s.output_rms_l_db
        m.rmsR = s.output_rms_r_db
        m.lufs = s.momentary_lufs
        m.gateGR = s.gate_gr_db
        m.deesserGR = s.deesser_gr_db
        m.compGR = s.comp_gr_db
        m.limiterGR = s.limiter_gr_db
        m.clipped = s.clipped
        var spec = [Float](repeating: -96, count: Int(VOX_SPECTRUM_BINS))
        withUnsafeBytes(of: s.spectrum_db) { raw in
            let buf = raw.bindMemory(to: Float.self)
            for i in 0..<min(buf.count, spec.count) { spec[i] = buf[i] }
        }
        m.spectrum = spec
        return m
    }
}

public struct AppPreferences: Codable, Equatable {
    public var launchAtLogin: Bool
    public var autoCheckUpdates: Bool

    public init(launchAtLogin: Bool = false, autoCheckUpdates: Bool = true) {
        self.launchAtLogin = launchAtLogin
        self.autoCheckUpdates = autoCheckUpdates
    }
}

public struct AppConfiguration: Codable {
    public var channels: [ChannelModel]
    public var monitorOutputUID: String
    public var bufferFrames: UInt32
    public var sampleRate: Double
    public var monitorMasterVolume: Float
    public var streamMasterVolume: Float
    public var micFXMasterVolume: Float
    public var monitorMasterMuted: Bool
    public var streamMasterMuted: Bool
    public var micFXMasterMuted: Bool
    public var apiPort: UInt16
    public var activePresetName: String
    public var customPresets: [VoicePreset]
    public var preferences: AppPreferences

    public init(
        channels: [ChannelModel],
        monitorOutputUID: String,
        bufferFrames: UInt32,
        sampleRate: Double = 48000,
        monitorMasterVolume: Float,
        streamMasterVolume: Float,
        micFXMasterVolume: Float,
        monitorMasterMuted: Bool,
        streamMasterMuted: Bool,
        micFXMasterMuted: Bool,
        apiPort: UInt16,
        activePresetName: String,
        customPresets: [VoicePreset] = [],
        preferences: AppPreferences = AppPreferences()
    ) {
        self.channels = channels
        self.monitorOutputUID = monitorOutputUID
        self.bufferFrames = bufferFrames
        self.sampleRate = sampleRate
        self.monitorMasterVolume = monitorMasterVolume
        self.streamMasterVolume = streamMasterVolume
        self.micFXMasterVolume = micFXMasterVolume
        self.monitorMasterMuted = monitorMasterMuted
        self.streamMasterMuted = streamMasterMuted
        self.micFXMasterMuted = micFXMasterMuted
        self.apiPort = apiPort
        self.activePresetName = activePresetName
        self.customPresets = customPresets
        self.preferences = preferences
    }

    enum CodingKeys: String, CodingKey {
        case channels, monitorOutputUID, bufferFrames, sampleRate
        case monitorMasterVolume, streamMasterVolume, micFXMasterVolume
        case monitorMasterMuted, streamMasterMuted, micFXMasterMuted
        case apiPort, activePresetName, customPresets, preferences
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        channels = try c.decode([ChannelModel].self, forKey: .channels)
        monitorOutputUID = try c.decode(String.self, forKey: .monitorOutputUID)
        bufferFrames = try c.decode(UInt32.self, forKey: .bufferFrames)
        sampleRate = try c.decodeIfPresent(Double.self, forKey: .sampleRate) ?? 48000
        monitorMasterVolume = try c.decode(Float.self, forKey: .monitorMasterVolume)
        streamMasterVolume = try c.decode(Float.self, forKey: .streamMasterVolume)
        micFXMasterVolume = try c.decode(Float.self, forKey: .micFXMasterVolume)
        monitorMasterMuted = try c.decode(Bool.self, forKey: .monitorMasterMuted)
        streamMasterMuted = try c.decode(Bool.self, forKey: .streamMasterMuted)
        micFXMasterMuted = try c.decode(Bool.self, forKey: .micFXMasterMuted)
        apiPort = try c.decode(UInt16.self, forKey: .apiPort)
        activePresetName = try c.decode(String.self, forKey: .activePresetName)
        customPresets = try c.decodeIfPresent([VoicePreset].self, forKey: .customPresets) ?? []
        preferences = try c.decodeIfPresent(AppPreferences.self, forKey: .preferences) ?? AppPreferences()
    }
}
