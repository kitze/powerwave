import Foundation

public struct VoiceLabChannelMetrics: Codable, Equatable {
    public let peakDb: Float
    public let truePeakDbTP: Float
    public let rmsDb: Float
    public let integratedLufs: Float
    public let momentaryLufsMax: Float
    public let noiseFloorDb: Float
    public let snrDb: Float
    public let sub70HzPct: Float

    public init(
        peakDb: Float,
        truePeakDbTP: Float,
        rmsDb: Float,
        integratedLufs: Float,
        momentaryLufsMax: Float,
        noiseFloorDb: Float,
        snrDb: Float,
        sub70HzPct: Float
    ) {
        self.peakDb = peakDb
        self.truePeakDbTP = truePeakDbTP
        self.rmsDb = rmsDb
        self.integratedLufs = integratedLufs
        self.momentaryLufsMax = momentaryLufsMax
        self.noiseFloorDb = noiseFloorDb
        self.snrDb = snrDb
        self.sub70HzPct = sub70HzPct
    }
}

public struct VoiceLabMetricsSnapshot: Codable, Equatable {
    public let raw: VoiceLabChannelMetrics
    public let processed: VoiceLabChannelMetrics
    public let hardwareVerdict: String

    public init(raw: VoiceLabChannelMetrics, processed: VoiceLabChannelMetrics, hardwareVerdict: String) {
        self.raw = raw
        self.processed = processed
        self.hardwareVerdict = hardwareVerdict
    }
}

public struct VoiceLabRoutingSnapshot: Codable, Equatable {
    public let monitorVolume: Float
    public let streamVolume: Float
    public let micFXVolume: Float
    public let mutedMonitor: Bool
    public let mutedStream: Bool
    public let mutedMicFX: Bool
    public let driverLoaded: Bool
    public let monitorTapMode: String?

    public init(
        monitorVolume: Float,
        streamVolume: Float,
        micFXVolume: Float,
        mutedMonitor: Bool,
        mutedStream: Bool,
        mutedMicFX: Bool,
        driverLoaded: Bool,
        monitorTapMode: String? = nil
    ) {
        self.monitorVolume = monitorVolume
        self.streamVolume = streamVolume
        self.micFXVolume = micFXVolume
        self.mutedMonitor = mutedMonitor
        self.mutedStream = mutedStream
        self.mutedMicFX = mutedMicFX
        self.driverLoaded = driverLoaded
        self.monitorTapMode = monitorTapMode
    }
}

public struct VoiceLabHardwareSnapshot: Codable, Equatable {
    public let channelId: String
    public let channelName: String
    public let inputDeviceUID: String
    public let inputDeviceName: String
    public let inputMode: String
    public let inputGainDb: Float
    public let monitorOutputUID: String
    public let monitorOutputName: String
    public let routing: VoiceLabRoutingSnapshot

    public init(
        channelId: String,
        channelName: String,
        inputDeviceUID: String,
        inputDeviceName: String,
        inputMode: String,
        inputGainDb: Float,
        monitorOutputUID: String,
        monitorOutputName: String,
        routing: VoiceLabRoutingSnapshot
    ) {
        self.channelId = channelId
        self.channelName = channelName
        self.inputDeviceUID = inputDeviceUID
        self.inputDeviceName = inputDeviceName
        self.inputMode = inputMode
        self.inputGainDb = inputGainDb
        self.monitorOutputUID = monitorOutputUID
        self.monitorOutputName = monitorOutputName
        self.routing = routing
    }
}

public struct VoiceLabDSPSnapshot: Codable, Equatable {
    public let activePresetName: String
    public let bypassAll: Bool
    public let voiceIsolationEnabled: Bool
    public let voiceIsolationStrength: Float
    public let settings: DSPSettingsModel

    public init(
        activePresetName: String,
        bypassAll: Bool,
        voiceIsolationEnabled: Bool,
        voiceIsolationStrength: Float,
        settings: DSPSettingsModel
    ) {
        self.activePresetName = activePresetName
        self.bypassAll = bypassAll
        self.voiceIsolationEnabled = voiceIsolationEnabled
        self.voiceIsolationStrength = voiceIsolationStrength
        self.settings = settings
    }
}

public struct VoiceLabPluginSnapshot: Codable, Equatable {
    public let slotId: String
    public let format: String
    public let name: String
    public let vendor: String
    public let componentId: String
    public let bypassed: Bool
    public let parameters: [String: Double]
    public let stateBase64: String?

    public init(
        slotId: String,
        format: String,
        name: String,
        vendor: String,
        componentId: String,
        bypassed: Bool,
        parameters: [String: Double],
        stateBase64: String?
    ) {
        self.slotId = slotId
        self.format = format
        self.name = name
        self.vendor = vendor
        self.componentId = componentId
        self.bypassed = bypassed
        self.parameters = parameters
        self.stateBase64 = stateBase64
    }
}

public struct VoiceLabFilesManifest: Codable, Equatable {
    public let rawWav: String
    public let processedWav: String

    public init(rawWav: String = "raw.wav", processedWav: String = "processed.wav") {
        self.rawWav = rawWav
        self.processedWav = processedWav
    }
}

public struct VoiceLabTakeSnapshot: Codable, Equatable, Identifiable {
    public let schemaVersion: Int
    public let id: String
    public let createdAt: Date
    public var label: String
    public var notes: String
    public let durationSeconds: Double
    public let sampleRate: Double
    public let channels: Int
    public let frameCount: Int
    public let bufferFrames: UInt32
    public let appVersion: String
    public let gitCommit: String
    public let files: VoiceLabFilesManifest
    public let hardware: VoiceLabHardwareSnapshot
    public let dsp: VoiceLabDSPSnapshot
    public let plugins: [VoiceLabPluginSnapshot]
    public let metrics: VoiceLabMetricsSnapshot

    public init(
        schemaVersion: Int = 1,
        id: String,
        createdAt: Date,
        label: String,
        notes: String,
        durationSeconds: Double,
        sampleRate: Double,
        channels: Int,
        frameCount: Int,
        bufferFrames: UInt32,
        appVersion: String,
        gitCommit: String,
        files: VoiceLabFilesManifest = VoiceLabFilesManifest(),
        hardware: VoiceLabHardwareSnapshot,
        dsp: VoiceLabDSPSnapshot,
        plugins: [VoiceLabPluginSnapshot],
        metrics: VoiceLabMetricsSnapshot
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.createdAt = createdAt
        self.label = label
        self.notes = notes
        self.durationSeconds = durationSeconds
        self.sampleRate = sampleRate
        self.channels = channels
        self.frameCount = frameCount
        self.bufferFrames = bufferFrames
        self.appVersion = appVersion
        self.gitCommit = gitCommit
        self.files = files
        self.hardware = hardware
        self.dsp = dsp
        self.plugins = plugins
        self.metrics = metrics
    }
}

public struct VoiceLabTakeIndexEntry: Codable, Equatable, Identifiable {
    public let id: String
    public let folderName: String
    public let createdAt: Date
    public let label: String
    public let notes: String
    public let durationSeconds: Double
    public let presetName: String
    public let metrics: VoiceLabMetricsSnapshot
    public let pluginCount: Int
    public let voiceIsolationEnabled: Bool

    public init(from snapshot: VoiceLabTakeSnapshot, folderName: String) {
        self.id = snapshot.id
        self.folderName = folderName
        self.createdAt = snapshot.createdAt
        self.label = snapshot.label
        self.notes = snapshot.notes
        self.durationSeconds = snapshot.durationSeconds
        self.presetName = snapshot.dsp.activePresetName
        self.metrics = snapshot.metrics
        self.pluginCount = snapshot.plugins.count
        self.voiceIsolationEnabled = snapshot.dsp.voiceIsolationEnabled
    }
}

public struct VoiceLabTake: Identifiable, Equatable {
    public var id: String { snapshot.id }
    public var snapshot: VoiceLabTakeSnapshot
    public let folderURL: URL

    public var rawWavURL: URL { folderURL.appendingPathComponent(snapshot.files.rawWav) }
    public var processedWavURL: URL { folderURL.appendingPathComponent(snapshot.files.processedWav) }
    public var snapshotURL: URL { folderURL.appendingPathComponent("snapshot.json") }

    public init(snapshot: VoiceLabTakeSnapshot, folderURL: URL) {
        self.snapshot = snapshot
        self.folderURL = folderURL
    }
}

public struct VoiceLabDSPParamDiff: Identifiable, Equatable {
    public let id: String
    public let label: String
    public let fromValue: String
    public let toValue: String

    public var summary: String { "\(label) \(fromValue)→\(toValue)" }
}

public extension VoiceLabTakeSnapshot {
    static func diffDSP(from a: VoiceLabTakeSnapshot, to b: VoiceLabTakeSnapshot) -> [VoiceLabDSPParamDiff] {
        var diffs: [VoiceLabDSPParamDiff] = []

        func addStr(_ id: String, _ label: String, _ va: String, _ vb: String) {
            if va != vb { diffs.append(VoiceLabDSPParamDiff(id: id, label: label, fromValue: va, toValue: vb)) }
        }
        func addFloat(_ id: String, _ label: String, _ va: Float, _ vb: Float, _ fmt: String, tol: Float = 0.05) {
            if abs(va - vb) >= tol {
                diffs.append(VoiceLabDSPParamDiff(id: id, label: label, fromValue: String(format: fmt, va), toValue: String(format: fmt, vb)))
            }
        }
        func addBool(_ id: String, _ label: String, _ va: Bool, _ vb: Bool) {
            if va != vb {
                diffs.append(VoiceLabDSPParamDiff(id: id, label: label, fromValue: va ? "ON" : "OFF", toValue: vb ? "ON" : "OFF"))
            }
        }

        addStr("preset", "Preset", a.dsp.activePresetName, b.dsp.activePresetName)
        addBool("bypass", "Bypass", a.dsp.bypassAll, b.dsp.bypassAll)
        addBool("ane", "ANE Iso", a.dsp.voiceIsolationEnabled, b.dsp.voiceIsolationEnabled)
        if a.dsp.voiceIsolationEnabled || b.dsp.voiceIsolationEnabled {
            addFloat("ane-str", "ANE %", a.dsp.voiceIsolationStrength * 100, b.dsp.voiceIsolationStrength * 100, "%.0f%%", tol: 1.0)
        }

        let da = a.dsp.settings, db = b.dsp.settings
        addFloat("gain", "Gain", da.inputGainDb, db.inputGainDb, "%+.1fdB")
        addBool("hpf-en", "HPF", da.hpfEnabled, db.hpfEnabled)
        addFloat("hpf-f", "HPF Freq", da.hpfFreqHz, db.hpfFreqHz, "%.0fHz", tol: 1.0)
        addBool("gate-en", "Gate", da.gateEnabled, db.gateEnabled)
        addFloat("gate-th", "Gate Th", da.gateThresholdDb, db.gateThresholdDb, "%.0fdB", tol: 0.5)
        addFloat("gate-rg", "Gate Rng", da.gateRangeDb, db.gateRangeDb, "%.0fdB", tol: 0.5)
        addBool("eq-en", "EQ", da.eqEnabled, db.eqEnabled)
        for i in 0..<min(da.eqBands.count, db.eqBands.count) {
            let ba = da.eqBands[i], bb = db.eqBands[i]
            addBool("eq\(i)-en", ba.name, ba.enabled, bb.enabled)
            addFloat("eq\(i)-g", "\(ba.name) G", ba.gainDb, bb.gainDb, "%+.1fdB", tol: 0.1)
            addFloat("eq\(i)-f", "\(ba.name) F", ba.freqHz, bb.freqHz, "%.0fHz", tol: 5.0)
        }
        addBool("ds-en", "De-Ess", da.deesserEnabled, db.deesserEnabled)
        addFloat("ds-f", "De-Ess F", da.deesserFreqHz, db.deesserFreqHz, "%.0fHz", tol: 10.0)
        addFloat("ds-th", "De-Ess Th", da.deesserThresholdDb, db.deesserThresholdDb, "%.0fdB", tol: 0.5)
        addBool("cmp-en", "Comp", da.compEnabled, db.compEnabled)
        addFloat("cmp-th", "Comp Th", da.compThresholdDb, db.compThresholdDb, "%.0fdB", tol: 0.5)
        addFloat("cmp-r", "Comp R", da.compRatio, db.compRatio, "%.1f:1", tol: 0.1)
        addFloat("cmp-m", "Comp Mk", da.compMakeupDb, db.compMakeupDb, "%+.1fdB", tol: 0.1)
        addBool("lim-en", "Limiter", da.limiterEnabled, db.limiterEnabled)
        addFloat("lim-c", "Lim Ceil", da.limiterCeilingDb, db.limiterCeilingDb, "%.1fdB", tol: 0.1)

        let plugA = a.plugins.map { "\($0.name)(\($0.bypassed ? "byp" : "on"))" }.joined(separator: ",")
        let plugB = b.plugins.map { "\($0.name)(\($0.bypassed ? "byp" : "on"))" }.joined(separator: ",")
        addStr("plugins", "Plugins", plugA.isEmpty ? "none" : plugA, plugB.isEmpty ? "none" : plugB)
        return diffs
    }
}
