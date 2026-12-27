import SwiftUI
import AppKit
import AVFoundation
import Combine
import ServiceManagement
import GlinkKit

/// Dedicated high-frequency telemetry publisher so root AppState never triggers
/// full-tree SwiftUI rebuilds on meter ticks.
@MainActor
public final class MeterBus: ObservableObject {
    @Published public var channelMeters: [String: MeterData] = [:]
    @Published public var busMeters: [BusID: MeterData] = [:]
    @Published public var cpuLoadPercent: Double = 0
    @Published public var xrunCount: Int = 0
}

public enum WorkspaceTab: String, CaseIterable, Identifiable {
    case studio = "Studio"
    case voiceLab = "Voice Lab"

    public var id: String { rawValue }
}

public enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case audio = "Audio"
    case driver = "Driver"
    case integrations = "Integrations"
    case voiceLab = "Voice Lab"
    case reports = "My Reports"

    public var id: String { rawValue }

    public static func from(actionKey: String) -> SettingsTab? {
        switch actionKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "general", "updates": return .general
        case "audio": return .audio
        case "driver", "hal": return .driver
        case "integrations", "mcp", "freedeck": return .integrations
        case "voicelab", "voice_lab", "voice lab": return .voiceLab
        case "reports", "my_reports", "my reports", "feedback": return .reports
        default: return nil
        }
    }
}

public enum UpdateCheckStatus: Equatable {
    case idle
    case checking
    case upToDate(String)
    case feedUnavailable(String)
    case error(String)

    public var displayText: String? {
        switch self {
        case .idle: return nil
        case .checking: return "Checking for updates…"
        case .upToDate(let msg), .feedUnavailable(let msg), .error(let msg): return msg
        }
    }

    public var statusKey: String {
        switch self {
        case .idle: return "idle"
        case .checking: return "checking"
        case .upToDate: return "upToDate"
        case .feedUnavailable: return "feedUnavailable"
        case .error: return "error"
        }
    }
}

/// Dedicated 24fps telemetry publisher for Voice Lab waveforms, record timer, and playhead
/// so root AppState never invalidates sliders, knobs, or preset pills during capture/playback.
@MainActor
public final class VoiceLabTelemetry: ObservableObject {
    @Published public var recordProgress: Double = 0
    @Published public var recordElapsedSeconds: Double = 0
    @Published public var liveRawWaveform: [WaveformBucket] = []
    @Published public var liveProcWaveform: [WaveformBucket] = []
    @Published public var playbackProgress: Double = 0
    @Published public var auditionPeakDb: Float = -96
    @Published public var auditionLufs: Float = -70
    @Published public var auditionGateGR: Float = 0
    @Published public var auditionDeesserGR: Float = 0
    @Published public var auditionCompGR: Float = 0
    @Published public var auditionLimiterGR: Float = 0
}

private struct LiveMicUndoSnapshot {
    let channelID: String
    let dsp: DSPSettingsModel
    let voiceIsolationEnabled: Bool
    let voiceIsolationStrength: Float
    let presetName: String
}

@MainActor
public final class AppState: ObservableObject {
    public let meters = MeterBus()
    public let voiceLabTelemetry = VoiceLabTelemetry()

    @Published public var selectedWorkspaceTab: WorkspaceTab = .studio

    @Published public var channels: [ChannelModel] = []
    @Published public var selectedChannelID: String = "mic-1"

    @Published public var inputDevices: [CoreAudioDeviceInfo] = []
    @Published public var outputDevices: [CoreAudioDeviceInfo] = []
    @Published public var monitorOutputUID: String = ""
    @Published public var bufferFrames: UInt32 = 64
    @Published public var sampleRate: Double = 48000

    @Published public var monitorMasterVolume: Float = 1.0
    @Published public var streamMasterVolume: Float = 1.0
    @Published public var micFXMasterVolume: Float = 1.0
    @Published public var monitorMasterMuted: Bool = false
    @Published public var streamMasterMuted: Bool = false
    @Published public var micFXMasterMuted: Bool = false

    @Published public var channelErrors: [String: String] = [:]

    @Published public var availablePlugins: [AvailablePlugin] = []
    @Published public var activePresetName: String = "SM7B Broadcast"
    @Published public var customPresets: [VoicePreset] = []
    @Published public var preferences: AppPreferences = AppPreferences()

    @Published public var driverLoaded: Bool = false
    @Published public var driverStatus: DriverStatus = .notInstalled(bundled: nil)
    @Published public var latencyMs: Double = 3.67
    @Published public var apiPort: UInt16 = VoxCoreStorage.defaultControlPort
    @Published public var wsClientsCount: Int = 0

    // UI sheet state
    @Published public var showPluginBrowser: Bool = false
    @Published public var showAddApp: Bool = false
    @Published public var showSettings: Bool = false
    @Published public var showFeedbackSheet: Bool = false
    @Published public var selectedSettingsTab: SettingsTab = .general
    public private(set) var glinkStore: GlinkStore? = nil
    @Published public var updateCheckStatus: UpdateCheckStatus = .idle
    @Published public var showMicPicker: Bool = false
    @Published public var showOnboarding: Bool = false
    @Published public var onboardingStep: Int = 1
    // Transient programmatic UI capture state (never persisted)
    @Published public var expandedChainStageID: String? = nil
    @Published public var studioScrollTarget: String? = nil
    @Published public var studioScrollRequestID: Int = 0
    @Published public var addAppPreselectedBundleIDs: [String] = []
    @Published public var addAppPreselectedGroupName: String = ""
    @Published public var addAppExcludedBundleIDs: Set<String> = []
    @Published public var addAppOnlyWithIcons: Bool = false

    public let isStudioPreview: Bool = CommandLine.arguments.contains("--studio-preview")
        || ProcessInfo.processInfo.environment["POWERWAVE_STUDIO_PREVIEW"] == "1"

    // Voice Lab state & persistent history
    @Published public var isVoiceLabRecording: Bool = false
    @Published public var voiceLabProgress: Double = 0
    @Published public var voiceLabDurationSeconds: Double = 5.0
    @Published public var voiceLabTakes: [VoiceLabTake] = []
    @Published public var selectedTakeID: String? = nil
    @Published public var compareTakeID: String? = nil
    @Published public var voiceLabPlaying: Bool = false
    @Published public var voiceLabPlaybackSlot: VoiceLabRecorder.PlaybackSlot = .takeAProcessed
    @Published public var voiceLabPlaybackProgress: Double = 0
    @Published public var voiceLabStatusMessage: String? = nil
    @Published public var voiceLabRawWaveform: [WaveformBucket] = []
    @Published public var voiceLabProcWaveform: [WaveformBucket] = []
    @Published public var voiceLabAuditionWaveform: [WaveformBucket] = []
    @Published public var voiceLabAuditionMetrics: VoiceLabChannelMetrics? = nil
    @Published public var voiceLabAuditionPresetName: String = "SM7B Broadcast"
    @Published public var voiceLabAuditionDSP: DSPSettingsModel = SM7BPresets.all[0].dsp
    @Published public var voiceLabAuditionANEEnabled: Bool = false
    @Published public var voiceLabAuditionANEStrength: Float = 0.65
    @Published public var voiceLabAuditionANERendering: Bool = false
    @Published public var voiceLabAuditionANEUnavailable: Bool = false
    @Published public var selectedEQBandIndex: Int = 0
    @Published public var voiceLabLoopEnabled: Bool = true
    @Published public var voiceLabLoopStart: Double = 0.0
    @Published public var voiceLabLoopEnd: Double = 1.0
    @Published public var canUndoLiveMicApply: Bool = false

    public let engine = VoxAudioEngine()
    public let dataDirectory: URL
    public let voiceLabStore: VoiceLabStore
    public let mcpTokenURL: URL
    @Published public private(set) var mcpToken: String
    public var onCheckForUpdates: (() -> Void)?
    public var onSyncUpdaterPreferences: ((Bool, Bool, String) -> Void)?
    private let engineQueue = DispatchQueue(label: "io.kitze.powerwave.engine.control", qos: .userInitiated)
    private let engineEnabled: Bool
    private var server: ControlServer
    private var meterTimer: Timer?
    private var topologyDebounceWork: DispatchWorkItem?
    private var topologyFollowupWork: DispatchWorkItem?
    private var configSaveWorkItem: DispatchWorkItem?
    private var broadcastWorkItem: DispatchWorkItem?
    private var auditionRenderTask: Task<Void, Never>?
    private var auditionANETask: Task<Void, Never>?
    private var cachedTakeARawL: [Float] = []
    private var cachedTakeARawR: [Float] = []
    private var cachedTakeASampleRate: Double = 48000
    private var cachedANEKey: String? = nil
    private var liveMicUndoSnapshot: LiveMicUndoSnapshot? = nil
    private var pendingForceReconnect: Bool = false
    private let configURL: URL

    public init(dataDirectoryOverride: URL? = nil, startEngineAndServer: Bool = true) {
        self.engineEnabled = startEngineAndServer
        let appSup = dataDirectoryOverride ?? VoxCoreStorage.appSupportDirectory()
        try? FileManager.default.createDirectory(at: appSup, withIntermediateDirectories: true)
        self.dataDirectory = appSup
        self.configURL = appSup.appendingPathComponent("config.json")
        self.voiceLabStore = VoiceLabStore(directory: VoxCoreStorage.recordingsDirectory(baseDir: appSup))
        let tokenURL = VoxCoreStorage.mcpTokenURL(baseDir: appSup)
        self.mcpTokenURL = tokenURL
        if let envToken = (ProcessInfo.processInfo.environment["POWERWAVE_MCP_TOKEN"] ?? ProcessInfo.processInfo.environment["VOXCORE_MCP_TOKEN"])?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !envToken.isEmpty {
            self.mcpToken = envToken
        } else {
            self.mcpToken = (try? VoxCoreStorage.loadOrCreateMCPToken(baseDir: appSup)) ?? ""
        }
        let initialPort = VoxCoreStorage.defaultControlPort
        self.apiPort = initialPort
        self.server = ControlServer(port: initialPort)

        refreshDevices()
        if startEngineAndServer {
            availablePlugins = PluginScanner.scanAll()
        }

        if !loadConfiguration() {
            setupDefaultWorkspace()
        } else if VoxCoreStorage.isDevBuild && apiPort == 48955 {
            apiPort = 48956
        }

        if server.port != apiPort {
            server = ControlServer(port: apiPort)
        }

        voiceLabAuditionPresetName = activePresetName
        voiceLabDurationSeconds = preferences.voiceLabDefaultDurationSeconds
        if let mic = channels.first(where: { $0.kind.isHardware }) ?? channels.first {
            voiceLabAuditionDSP = mic.dsp
            voiceLabAuditionANEEnabled = mic.voiceIsolationEnabled
            voiceLabAuditionANEStrength = mic.voiceIsolationStrength
        }
        engine.voiceLab.loopEnabled = voiceLabLoopEnabled
        engine.voiceLab.prepareAuditionEngine(sampleRate: sampleRate, dsp: voiceLabAuditionDSP)

        voiceLabTakes = voiceLabStore.loadAllTakes()
        if let first = voiceLabTakes.first {
            selectedTakeID = first.id
            loadTakeIntoPlaybackSlotA(first)
        }

        engine.setSampleRate(sampleRate)
        refreshDisplayedLatency()

        engine.onHardwareTopologyChanged = { [weak self] serviceRestarted in
            Task { @MainActor [weak self] in
                self?.scheduleHardwareTopologyReconnect(serviceRestarted: serviceRestarted)
            }
        }
        engine.onPluginStateChanged = { [weak self] in
            Task { @MainActor [weak self] in
                self?.saveConfiguration()
            }
        }

        if isStudioPreview {
            applyStudioPreviewHardwareAndChannels()
        }

        if let intakeKey = GlinkFeedbackService.resolveIntakeKey(),
           let cfg = GlinkFeedbackService.makeConfiguration(
               intakeKey: intakeKey,
               diagnosticsProvider: { [weak self] in
                   await MainActor.run {
                       guard let self else { return nil }
                       let rig = self.channels.first(where: { $0.kind.isHardware })?.name
                       let drv: String
                       switch self.driverStatus {
                       case .upToDate(let v): drv = "v\(v.display) live"
                       case .updateAvailable(let inst, let bundled): drv = "v\(inst.display) (update v\(bundled.display) available)"
                       case .installedNotLoaded(let v): drv = "v\(v.display) installed, not loaded"
                       case .notInstalled: drv = "not installed"
                       }
                       return GlinkFeedbackService.formatDiagnostics(
                           appVersion: VoxCoreStorage.appVersion,
                           sampleRate: self.sampleRate,
                           bufferFrames: self.bufferFrames,
                           latencyMs: self.latencyMs,
                           driverSummary: drv,
                           channelCount: self.channels.count,
                           detectedRig: rig
                       )
                   }
               }
           ) {
            self.glinkStore = GlinkStore(configuration: cfg)
        }

        if startEngineAndServer {
            if !isStudioPreview {
                ensureMicrophonePermission()
            }
            startControlServer()
            startMeterLoop()
            if !isStudioPreview {
                startEngine(forceRestart: true)
                if !preferences.onboardingCompleted {
                    onboardingStep = 1
                    showOnboarding = true
                }
            }
        }
    }

    private func applyStudioPreviewHardwareAndChannels() {
        let previewDev = CoreAudioDeviceInfo(
            objectID: 99901,
            uid: "AppleUSBAudioEngine:Focusrite:Scarlett 4i4 USB:STUDIO01:1,2",
            name: "Scarlett 4i4 USB",
            manufacturer: "Focusrite",
            inputChannels: 4,
            outputChannels: 4,
            sampleRate: 48000,
            isVirtual: false
        )
        inputDevices.removeAll { $0.uid == previewDev.uid }
        inputDevices.insert(previewDev, at: 0)
        outputDevices.removeAll { $0.uid == previewDev.uid }
        outputDevices.insert(previewDev, at: 0)
        monitorOutputUID = previewDev.uid
        sampleRate = 48000
        bufferFrames = 64
        driverLoaded = true
        driverStatus = .upToDate(version: DriverBundleVersion(shortVersion: VoxCoreStorage.appVersion, buildVersion: VoxCoreStorage.appVersion))
        preferences.onboardingCompleted = true
        showOnboarding = false

        let crisp = SM7BPresets.all[1]
        activePresetName = crisp.name
        voiceLabAuditionPresetName = crisp.name
        voiceLabAuditionDSP = crisp.dsp
        voiceLabAuditionANEEnabled = true
        voiceLabAuditionANEStrength = 0.896
        engine.voiceLab.prepareAuditionEngine(sampleRate: sampleRate, dsp: crisp.dsp)

        var mic = ChannelModel(
            id: "mic-1",
            name: "SM7B Mic",
            kind: .hardwareInput(deviceUID: previewDev.uid, inputMode: .monoCh1),
            sfSymbol: "mic.fill",
            accentHex: "#78B6FF",
            micProfileID: "shure-sm7b",
            interfaceProfileID: "focusrite-scarlett-4i4-3rd"
        )
        mic.dsp = crisp.dsp
        mic.presetName = crisp.name
        mic.voiceIsolationEnabled = true
        mic.voiceIsolationStrength = 0.896
        mic.monitorTapMode = .dspOnly
        mic.monitorVolume = 1.0
        mic.mutedMonitor = false
        mic.streamVolume = 1.0
        mic.micFXVolume = 1.0
        mic.linkMonitorStream = false

        var freedeck = ChannelModel(
            id: "app-freedeck",
            name: "Freedeck",
            kind: .singleAppTap(bundleID: "com.kitze.freedeck", appName: "Freedeck"),
            sfSymbol: "square.grid.2x2.fill",
            accentHex: "#78B6FF"
        )
        freedeck.monitorVolume = 0.55
        freedeck.streamVolume = 0.55
        freedeck.micFXVolume = 0.0
        freedeck.mutedMicFX = true
        freedeck.linkMonitorStream = false
        freedeck.dsp.bypassAll = true

        var music = ChannelModel(
            id: "app-music",
            name: "Apple Music",
            kind: .singleAppTap(bundleID: "com.apple.Music", appName: "Apple Music"),
            sfSymbol: "music.note",
            accentHex: "#78B6FF"
        )
        music.monitorVolume = 0.48
        music.streamVolume = 0.48
        music.micFXVolume = 0.0
        music.mutedMicFX = true
        music.linkMonitorStream = true
        music.linkOffsetDb = 0.0
        music.dsp.bypassAll = true

        channels = [mic, freedeck, music]
        selectedChannelID = mic.id
        channelErrors = [:]
        refreshDisplayedLatency()
    }

    public func setSampleRate(_ rate: Double) {
        let allowed: [Double] = [44100, 48000, 96000]
        guard allowed.contains(rate) else { return }
        sampleRate = rate
        engine.setSampleRate(rate)
        refreshDisplayedLatency()
        saveConfiguration()
        startEngine(forceRestart: true)
        server.broadcastState()
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        preferences.launchAtLogin = enabled
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSLog("[VoxCore] SMAppService login item update failed: %@", error.localizedDescription)
            }
        }
        saveConfiguration()
    }

    public func setAutoCheckUpdates(_ enabled: Bool) {
        preferences.autoCheckUpdates = enabled
        onSyncUpdaterPreferences?(preferences.autoCheckUpdates, preferences.autoDownloadUpdates, preferences.updateChannel)
        saveConfiguration()
    }

    public func setAutoDownloadUpdates(_ enabled: Bool) {
        preferences.autoDownloadUpdates = enabled
        onSyncUpdaterPreferences?(preferences.autoCheckUpdates, preferences.autoDownloadUpdates, preferences.updateChannel)
        saveConfiguration()
    }

    public func setUpdateChannel(_ channel: String) {
        let normalized = channel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "dev" ? "dev" : "stable"
        preferences.updateChannel = normalized
        onSyncUpdaterPreferences?(preferences.autoCheckUpdates, preferences.autoDownloadUpdates, preferences.updateChannel)
        saveConfiguration()
    }

    public func setShowMenuBarIcon(_ enabled: Bool) {
        let nextKeepAlive = enabled ? preferences.keepAliveInMenuBar : false
        guard preferences.showMenuBarIcon != enabled || preferences.keepAliveInMenuBar != nextKeepAlive else { return }
        preferences.showMenuBarIcon = enabled
        preferences.keepAliveInMenuBar = nextKeepAlive
        saveConfiguration()
    }

    public func setKeepAliveInMenuBar(_ enabled: Bool) {
        let next = preferences.showMenuBarIcon ? enabled : false
        guard preferences.keepAliveInMenuBar != next else { return }
        preferences.keepAliveInMenuBar = next
        saveConfiguration()
    }

    public func checkForUpdates() {
        if let hook = onCheckForUpdates {
            hook()
        } else {
            updateCheckStatus = .feedUnavailable(
                VoxCoreStorage.isDevBuild
                    ? "Updates disabled in Dev builds."
                    : "Update feed not published yet · v\(VoxCoreStorage.appVersion)"
            )
        }
    }

    @discardableResult
    public func rotateMCPToken() throws -> String {
        let fresh = try VoxCoreStorage.rotateMCPToken(baseDir: dataDirectory)
        mcpToken = fresh
        server.setMCPAuthToken(fresh)
        server.broadcastState()
        return fresh
    }

    public func setVoiceLabDefaultDuration(_ seconds: Double) {
        let clamped = max(1.0, min(15.0, seconds))
        preferences.voiceLabDefaultDurationSeconds = clamped
        voiceLabDurationSeconds = clamped
        saveConfiguration()
    }

    public func setVoiceLabMaxTakes(_ maxTakes: Int) {
        let clamped = max(0, maxTakes)
        preferences.voiceLabMaxTakes = clamped
        if clamped > 0 {
            let removed = voiceLabStore.enforceRetention(maxTakes: clamped)
            if removed > 0 {
                voiceLabTakes = voiceLabStore.loadAllTakes()
                if let sel = selectedTakeID, !voiceLabTakes.contains(where: { $0.id == sel }) {
                    selectedTakeID = voiceLabTakes.first?.id
                    if let next = voiceLabTakes.first {
                        loadTakeIntoPlaybackSlotA(next)
                    } else {
                        engine.voiceLab.stopPlayback()
                        voiceLabPlaying = false
                    }
                }
            }
        }
        saveConfiguration()
    }

    public func resetPrimaryDSPToDefaults() {
        guard let mic = primaryHardwareChannel(),
              let idx = channels.firstIndex(where: { $0.id == mic.id }) else { return }
        if let profile = MicrophoneLibrary.profile(id: channels[idx].micProfileID) {
            channels[idx].dsp = profile.recommendedDSP
            channels[idx].voiceIsolationEnabled = profile.recommendedVoiceIsolation
            channels[idx].voiceIsolationStrength = profile.recommendedVoiceIsolationStrength
            activePresetName = profile.displayName
        } else {
            let broadcast = SM7BPresets.all[0]
            channels[idx].dsp = broadcast.dsp
            channels[idx].voiceIsolationEnabled = broadcast.voiceIsolation
            channels[idx].voiceIsolationStrength = broadcast.voiceIsolationStrength
            activePresetName = broadcast.name
        }
        channelDidMutate(channels[idx])
    }

    public func allPresets() -> [VoicePreset] {
        SM7BPresets.all + customPresets
    }

    public func findPreset(named nameOrId: String) -> VoicePreset? {
        allPresets().first {
            $0.name.caseInsensitiveCompare(nameOrId) == .orderedSame || $0.id == nameOrId
        }
    }

    public func saveCustomPreset(name: String, tag: String = "Custom", fromChannelID channelID: String, overwrite: Bool = true) throws -> VoicePreset {
        guard let ch = channels.first(where: { $0.id == channelID }) else {
            throw NSError(domain: "VoxCore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Channel not found"])
        }
        if SM7BPresets.all.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            throw NSError(domain: "VoxCore", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot overwrite built-in preset '\(name)'"])
        }
        if let existingIdx = customPresets.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            if !overwrite {
                throw NSError(domain: "VoxCore", code: 3, userInfo: [NSLocalizedDescriptionKey: "Preset '\(name)' already exists"])
            }
            let updated = VoicePreset(
                id: customPresets[existingIdx].id,
                name: name,
                tag: tag,
                isBuiltIn: false,
                voiceIsolation: ch.voiceIsolationEnabled,
                voiceIsolationStrength: ch.voiceIsolationStrength,
                dsp: ch.dsp,
                monitorTapMode: ch.monitorTapMode
            )
            customPresets[existingIdx] = updated
            if let cIdx = channels.firstIndex(where: { $0.id == channelID }) {
                channels[cIdx].presetName = updated.name
                if channels[cIdx].kind.isHardware {
                    activePresetName = updated.name
                }
            } else {
                activePresetName = updated.name
            }
            saveConfiguration()
            return updated
        }
        let slug = name.lowercased().replacingOccurrences(of: " ", with: "-")
        let preset = VoicePreset(
            id: "custom-\(slug)-\(UUID().uuidString.prefix(4).lowercased())",
            name: name,
            tag: tag,
            isBuiltIn: false,
            voiceIsolation: ch.voiceIsolationEnabled,
            voiceIsolationStrength: ch.voiceIsolationStrength,
            dsp: ch.dsp,
            monitorTapMode: ch.monitorTapMode
        )
        customPresets.append(preset)
        if let cIdx = channels.firstIndex(where: { $0.id == channelID }) {
            channels[cIdx].presetName = preset.name
            if channels[cIdx].kind.isHardware {
                activePresetName = preset.name
            }
        } else {
            activePresetName = preset.name
        }
        saveConfiguration()
        return preset
    }

    @discardableResult
    public func deleteCustomPreset(named nameOrId: String) -> Bool {
        let before = customPresets.count
        customPresets.removeAll {
            $0.name.caseInsensitiveCompare(nameOrId) == .orderedSame || $0.id == nameOrId
        }
        guard customPresets.count != before else { return false }
        saveConfiguration()
        return true
    }

    @discardableResult
    public func addHardwareChannel(deviceUID: String, inputMode: HardwareInputMode, name: String) -> ChannelModel {
        let palette = ["#38BDF8", "#34D399", "#FBBF24", "#A78BFA", "#F87171"]
        let color = palette[channels.count % palette.count]
        var ch = ChannelModel(
            id: "hw-\(UUID().uuidString.prefix(8))",
            name: name,
            kind: .hardwareInput(deviceUID: deviceUID, inputMode: inputMode),
            sfSymbol: "mic.fill",
            accentHex: color
        )
        ch.monitorVolume = 0.0
        ch.mutedMonitor = true
        ch.streamVolume = 1.0
        ch.micFXVolume = 1.0
        ch.linkMonitorStream = false
        ch.monitorTapMode = .dspOnly
        channels.append(ch)
        selectedChannelID = ch.id
        saveConfiguration()
        server.broadcastState()
        guard engineEnabled else { return ch }
        let chs = channels, bf = bufferFrames, eng = engine
        engineQueue.async { [weak self] in
            eng.syncChannels(chs, bufferFrames: bf)
            let errs = eng.channelErrors
            Task { @MainActor [weak self] in
                self?.channelErrors = errs
                self?.server.broadcastState()
            }
        }
        return ch
    }

    public func reorderFXSlots(channelID: String, orderedSlotIDs: [String]) {
        guard let cIdx = channels.firstIndex(where: { $0.id == channelID }) else { return }
        var byID = Dictionary(uniqueKeysWithValues: channels[cIdx].fxSlots.map { ($0.id, $0) })
        var ordered: [FXSlotModel] = []
        for id in orderedSlotIDs {
            if let s = byID.removeValue(forKey: id) { ordered.append(s) }
        }
        for s in channels[cIdx].fxSlots where byID[s.id] != nil {
            ordered.append(s)
        }
        channels[cIdx].fxSlots = ordered
        engine.reorderPlugins(channelID: channelID, orderedSlotIDs: ordered.map(\.id))
        saveConfiguration()
        server.broadcastState()
    }

    public func driverStatusSummary() -> [String: Any] {
        switch driverStatus {
        case .notInstalled(let bundled):
            return ["state": "notInstalled", "loaded": false, "bundledVersion": bundled?.display as Any]
        case .updateAvailable(let installed, let bundled):
            return ["state": "updateAvailable", "loaded": true, "installedVersion": installed.display, "bundledVersion": bundled.display]
        case .installedNotLoaded(let version):
            return ["state": "installedNotLoaded", "loaded": false, "installedVersion": version.display]
        case .upToDate(let version):
            return ["state": "upToDate", "loaded": true, "installedVersion": version.display]
        }
    }

    public func refreshDisplayedLatency() {
        if let mic = primaryHardwareChannel() {
            let breakdown = engine.latencyBreakdown(forChannel: mic.id, channelModel: mic, bufferFramesOverride: bufferFrames)
            latencyMs = breakdown.monitorTotalMs
        } else {
            latencyMs = (Double(bufferFrames) / max(8000.0, sampleRate)) * 1000.0 * 2.0
        }
    }

    public func buildLatencyBreakdownDict(for ch: ChannelModel) -> [String: Any] {
        let b = engine.latencyBreakdown(forChannel: ch.id, channelModel: ch, bufferFramesOverride: bufferFrames)
        return [
            "channelId": b.channelID,
            "monitorTapMode": b.monitorTapMode.rawValue,
            "sampleRate": b.sampleRate,
            "bufferFrames": b.bufferFrames,
            "bufferRoundTripMs": b.bufferRoundTripMs,
            "dspLookaheadMs": b.dspLookaheadMs,
            "monitorSkippedPlugins": b.monitorSkippedPlugins,
            "monitorTotalMs": b.monitorTotalMs,
            "micFXTotalMs": b.micFXTotalMs,
            "streamTotalMs": b.streamTotalMs,
            "plugins": b.pluginLatencies.map { p in
                [
                    "slotId": p.slotID, "name": p.name, "format": p.format,
                    "bypassed": p.bypassed, "latencyMs": p.latencyMs, "includedInMonitor": p.includedInMonitor
                ] as [String: Any]
            }
        ]
    }

    public func prepareForTermination() {
        configSaveWorkItem?.cancel()
        configSaveWorkItem = nil
        auditionRenderTask?.cancel()
        auditionANETask?.cancel()
        saveConfiguration()
        server.stop()
        engine.stopAll()
    }

    public func scheduleConfigurationSave() {
        configSaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.saveConfiguration()
            }
        }
        configSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    public func scheduleStateBroadcast() {
        guard broadcastWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.broadcastWorkItem = nil
                self?.server.broadcastState()
            }
        }
        broadcastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: work)
    }

    public func importStableConfigIfDev() -> String {
        guard VoxCoreStorage.isDevBuild else { return "Only available in Dev builds." }
        do {
            let copied = try VoxCoreStorage.importStableConfigToDev(destConfigURL: configURL)
            guard copied else { return "No Stable config.json found." }
            _ = loadConfiguration()
            apiPort = 48956
            saveConfiguration()
            startEngine(forceRestart: true)
            return "Imported Stable config (port 48956)."
        } catch {
            return "Import failed: \(error.localizedDescription)"
        }
    }

    private func ensureMicrophonePermission() {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                if granted {
                    Task { @MainActor [weak self] in
                        self?.refreshDevicesAndReconnect()
                    }
                }
            }
        }
    }

    private func scheduleHardwareTopologyReconnect(serviceRestarted: Bool) {
        if serviceRestarted {
            pendingForceReconnect = true
        }
        topologyDebounceWork?.cancel()
        topologyFollowupWork?.cancel()

        let delay: TimeInterval = pendingForceReconnect ? 0.65 : 0.40
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let force = self.pendingForceReconnect
            self.pendingForceReconnect = false
            self.refreshDevices()
            self.startEngine(forceRestart: force)

            // After coreaudiod restarts, USB interfaces (usbaudiod) can finish enumerating 1-3s later.
            // Schedule one non-disruptive health check pass to attach any late-arriving device.
            if force {
                let followup = DispatchWorkItem { [weak self] in
                    guard let self = self else { return }
                    self.refreshDevices()
                    self.startEngine(forceRestart: false)
                }
                self.topologyFollowupWork = followup
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: followup)
            }
        }
        topologyDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func setupDefaultWorkspace() {
        // Auto-select Scarlett 4i4 USB if connected, else default input
        let scarlett = inputDevices.first { $0.name.localizedCaseInsensitiveContains("Scarlett") }
            ?? inputDevices.first
        let micUID = scarlett?.uid ?? CoreAudioDevices.defaultDeviceUID(isInput: true) ?? ""

        // Auto-select Arctis Nova Pro Wireless or default output for Monitor
        let arctis = outputDevices.first { $0.name.localizedCaseInsensitiveContains("Arctis") }
            ?? outputDevices.first { $0.uid == CoreAudioDevices.defaultDeviceUID(isInput: false) }
            ?? outputDevices.first
        monitorOutputUID = arctis?.uid ?? ""

        let broadcast = SM7BPresets.all[0]
        activePresetName = broadcast.name

        var mic = ChannelModel(
            id: "mic-1",
            name: "SM7B Mic",
            kind: .hardwareInput(deviceUID: micUID, inputMode: .monoCh1),
            sfSymbol: "mic.fill",
            accentHex: "#38BDF8",
            micProfileID: "shure-sm7b"
        )
        if let devName = scarlett?.name,
           case .exactMic(let detectedMic, _) = MicrophoneLibrary.detect(deviceName: devName, manufacturer: scarlett?.manufacturer ?? "", uid: micUID) {
            mic.name = detectedMic.model
            mic.micProfileID = detectedMic.id
            mic.dsp = detectedMic.recommendedDSP
            mic.voiceIsolationEnabled = detectedMic.recommendedVoiceIsolation
            mic.voiceIsolationStrength = detectedMic.recommendedVoiceIsolationStrength
            activePresetName = detectedMic.displayName
        } else {
            mic.dsp = broadcast.dsp
        }
        mic.monitorVolume = 0.0 // Don't echo self in headphones by default (unmute/raise to self-monitor!)
        mic.mutedMonitor = true
        mic.streamVolume = 1.0
        mic.micFXVolume = 1.0
        mic.linkMonitorStream = false

        // Pre-configure Kitze's Freedeck & Spotify channels (native macOS Process Taps!)
        var freedeck = ChannelModel(
            id: "app-freedeck",
            name: "Freedeck",
            kind: .singleAppTap(bundleID: "com.kitze.freedeck", appName: "Freedeck"),
            sfSymbol: "square.grid.2x2.fill",
            accentHex: "#A78BFA"
        )
        freedeck.monitorVolume = 0.70
        freedeck.streamVolume = 0.55
        freedeck.micFXVolume = 0.0
        freedeck.mutedMicFX = true
        freedeck.linkMonitorStream = false
        freedeck.dsp.bypassAll = true

        var spotify = ChannelModel(
            id: "app-spotify",
            name: "Spotify",
            kind: .singleAppTap(bundleID: "com.spotify.client", appName: "Spotify"),
            sfSymbol: "music.note",
            accentHex: "#34D399"
        )
        spotify.monitorVolume = 0.55
        spotify.streamVolume = 0.30
        spotify.micFXVolume = 0.0
        spotify.mutedMicFX = true
        spotify.linkMonitorStream = false
        spotify.dsp.bypassAll = true

        channels = [mic, freedeck, spotify]
        selectedChannelID = mic.id
        saveConfiguration()
    }

    public func refreshDevices() {
        inputDevices = CoreAudioDevices.inputDevices()
        outputDevices = CoreAudioDevices.outputDevices()
        driverLoaded = DriverInstaller.isDriverLoadedInCoreAudio
        driverStatus = DriverInstaller.driverStatus(isLoaded: driverLoaded)
    }

    public func refreshDevicesAndReconnect() {
        refreshDevices()
        startEngine(forceRestart: true)
    }

    public func rescanPlugins() {
        availablePlugins = PluginScanner.scanAll()
    }

    public func startEngine(forceRestart: Bool = false) {
        guard engineEnabled else { return }
        let chs = channels
        let bf = bufferFrames
        let monUID = monitorOutputUID
        let monV = monitorMasterVolume, strV = streamMasterVolume, mfxV = micFXMasterVolume
        let monM = monitorMasterMuted,  strM = streamMasterMuted,  mfxM = micFXMasterMuted
        let eng = engine
        let micDenied = (AVCaptureDevice.authorizationStatus(for: .audio) == .denied || AVCaptureDevice.authorizationStatus(for: .audio) == .restricted)
        engineQueue.async { [weak self] in
            eng.syncChannels(chs, bufferFrames: bf, forceRestart: forceRestart)
            eng.updateMasters(monVol: monV, strVol: strV, mfxVol: mfxV, monMute: monM, strMute: strM, mfxMute: mfxM)
            eng.startOutputs(monitorUID: monUID, bufferFrames: bf, forceRestart: forceRestart)
            let loaded = DriverInstaller.isDriverLoadedInCoreAudio
            var errs = eng.channelErrors
            if micDenied {
                for ch in chs where ch.kind.isHardware {
                    errs[ch.id] = "Microphone permission denied in System Settings → Privacy & Security → Microphone"
                }
            }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.driverLoaded = loaded
                self.refreshDisplayedLatency()
                self.channelErrors = errs
                self.server.broadcastState()
            }
        }
    }

    public func channelDidMutate(_ ch: ChannelModel, liveDrag: Bool = false) {
        if let idx = channels.firstIndex(where: { $0.id == ch.id }) {
            channels[idx] = ch
        }
        engine.updateChannel(ch)
        channelErrors = engine.channelErrors
        refreshDisplayedLatency()
        scheduleConfigurationSave()
        if liveDrag {
            scheduleStateBroadcast()
        } else {
            server.broadcastState()
        }
    }

    public func mastersDidMutate(liveDrag: Bool = false) {
        engine.updateMasters(
            monVol: monitorMasterVolume, strVol: streamMasterVolume, mfxVol: micFXMasterVolume,
            monMute: monitorMasterMuted, strMute: streamMasterMuted, mfxMute: micFXMasterMuted
        )
        scheduleConfigurationSave()
        if liveDrag {
            scheduleStateBroadcast()
        } else {
            server.broadcastState()
        }
    }

    public func setMonitorOutput(_ uid: String) {
        monitorOutputUID = uid
        if engineEnabled {
            let bf = bufferFrames
            let eng = engine
            engineQueue.async {
                eng.startOutputs(monitorUID: uid, bufferFrames: bf, forceRestart: true)
            }
        }
        saveConfiguration()
        server.broadcastState()
    }

    public func setBufferFrames(_ frames: UInt32) {
        bufferFrames = frames
        refreshDisplayedLatency()
        startEngine(forceRestart: true)
        saveConfiguration()
        server.broadcastState()
    }

    public func applyPreset(_ preset: VoicePreset, toChannelID id: String) {
        guard let idx = channels.firstIndex(where: { $0.id == id }) else { return }
        channels[idx].dsp = preset.dsp
        channels[idx].presetName = preset.name
        channels[idx].voiceIsolationEnabled = preset.voiceIsolation
        channels[idx].voiceIsolationStrength = preset.voiceIsolationStrength
        if let tap = preset.monitorTapMode {
            channels[idx].monitorTapMode = tap
        }
        if channels[idx].kind.isHardware {
            activePresetName = preset.name
        }
        channelDidMutate(channels[idx])
    }

    public func renameChannel(_ id: String, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = channels.firstIndex(where: { $0.id == id }) else { return }
        channels[idx].name = trimmed
        channelDidMutate(channels[idx])
    }

    public func resetChannelFaders(_ id: String) {
        guard let idx = channels.firstIndex(where: { $0.id == id }) else { return }
        channels[idx].setVolumeIndependent(1.0, for: .monitor)
        channels[idx].setVolumeIndependent(1.0, for: .stream)
        channels[idx].linkOffsetDb = 0.0
        channelDidMutate(channels[idx])
    }

    public func detectedHardware(for channel: ChannelModel) -> HardwareDetectionResult? {
        guard case .hardwareInput(let uid, _) = channel.kind else { return nil }
        let dev = inputDevices.first { $0.uid == uid }
        let name = dev?.name ?? channel.name
        let mfg = dev?.manufacturer ?? ""
        return MicrophoneLibrary.detect(
            deviceName: name,
            manufacturer: mfg,
            uid: uid,
            modelUID: dev?.modelUID ?? "",
            usbVendorID: dev?.usbVendorID,
            usbProductID: dev?.usbProductID
        )
    }

    public func detectedInterface(for channel: ChannelModel) -> AudioInterfaceProfile? {
        guard case .hardwareInput(let uid, _) = channel.kind else { return nil }
        let dev = inputDevices.first { $0.uid == uid }
        let name = dev?.name ?? channel.name
        return InterfaceLibrary.detect(
            deviceName: name,
            manufacturer: dev?.manufacturer ?? "",
            uid: uid,
            modelUID: dev?.modelUID ?? "",
            usbVendorID: dev?.usbVendorID,
            usbProductID: dev?.usbProductID
        )
    }

    public func activeInterfaceProfile(for channel: ChannelModel) -> AudioInterfaceProfile? {
        if let explicit = InterfaceLibrary.profile(id: channel.interfaceProfileID) {
            return explicit
        }
        return detectedInterface(for: channel)
    }

    public func selectInterfaceProfile(_ profile: AudioInterfaceProfile?, forChannelID channelID: String) {
        guard let idx = channels.firstIndex(where: { $0.id == channelID }) else { return }
        channels[idx].interfaceProfileID = profile?.id
        channelDidMutate(channels[idx])
    }

    public func openOnboarding(step: Int = 1) {
        onboardingStep = max(1, min(3, step))
        showOnboarding = true
    }

    public func completeOnboarding() {
        preferences.onboardingCompleted = true
        showOnboarding = false
        saveConfiguration()
        server.broadcastState()
    }

    public func selectMicrophoneProfile(_ profile: MicrophoneProfile, forChannelID channelID: String, applyPreset: Bool = true) {
        guard let idx = channels.firstIndex(where: { $0.id == channelID }) else { return }
        channels[idx].micProfileID = profile.id
        if applyPreset {
            channels[idx].dsp = profile.recommendedDSP
            channels[idx].voiceIsolationEnabled = profile.recommendedVoiceIsolation
            channels[idx].voiceIsolationStrength = profile.recommendedVoiceIsolationStrength
            activePresetName = profile.displayName
        }
        channelDidMutate(channels[idx])
    }

    public func addAppTapChannel(bundleID: String, appName: String) {
        addAppTapChannel(apps: [TappedApp(bundleID: bundleID, appName: appName)], name: appName)
    }

    @discardableResult
    public func addAppTapChannel(apps: [TappedApp], name: String? = nil) -> ChannelModel? {
        var seen = Set<String>()
        let uniqueApps = apps.filter { !$0.bundleID.isEmpty && seen.insert($0.bundleID).inserted }
        guard !uniqueApps.isEmpty else { return nil }

        if uniqueApps.count == 1,
           let existing = channels.first(where: { $0.kind.tappedBundleIDs == [uniqueApps[0].bundleID] }) {
            selectedChannelID = existing.id
            return existing
        }

        let resolvedName = (name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? (uniqueApps.count == 1 ? uniqueApps[0].appName : "App Group")
        let palette = ["#34D399", "#FBBF24", "#A78BFA", "#F87171", "#38BDF8"]
        let color = palette[channels.count % palette.count]
        var ch = ChannelModel(
            id: "app-\(UUID().uuidString.prefix(8))",
            name: resolvedName,
            kind: .appTap(apps: uniqueApps),
            sfSymbol: uniqueApps.count == 1 ? "app.badge.fill" : "square.stack.3d.up.fill",
            accentHex: color
        )
        ch.monitorVolume = 0.8
        ch.streamVolume = 0.6
        ch.micFXVolume = 0.0
        ch.mutedMicFX = true
        ch.linkMonitorStream = false
        ch.dsp.bypassAll = true
        channels.append(ch)
        selectedChannelID = ch.id
        saveConfiguration()
        server.broadcastState()
        guard engineEnabled else { return ch }
        let chs = channels, bf = bufferFrames, eng = engine
        engineQueue.async { [weak self] in
            eng.syncChannels(chs, bufferFrames: bf)
            let errs = eng.channelErrors
            Task { @MainActor [weak self] in
                self?.channelErrors = errs
                self?.server.broadcastState()
            }
        }
        return ch
    }

    public func updateAppTapChannel(channelID: String, apps: [TappedApp], name: String? = nil) {
        guard let idx = channels.firstIndex(where: { $0.id == channelID }) else { return }
        var seen = Set<String>()
        let uniqueApps = apps.filter { !$0.bundleID.isEmpty && seen.insert($0.bundleID).inserted }
        guard !uniqueApps.isEmpty else { return }
        channels[idx].kind = .appTap(apps: uniqueApps)
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            channels[idx].name = name
        }
        channelDidMutate(channels[idx])
        guard engineEnabled else { return }
        let chs = channels, bf = bufferFrames, eng = engine
        engineQueue.async { [weak self] in
            eng.syncChannels(chs, bufferFrames: bf)
            let errs = eng.channelErrors
            Task { @MainActor [weak self] in
                self?.channelErrors = errs
                self?.server.broadcastState()
            }
        }
    }

    public func removeChannel(_ id: String) {
        guard channels.count > 1 else { return }
        channels.removeAll { $0.id == id }
        if selectedChannelID == id {
            selectedChannelID = channels.first?.id ?? ""
        }
        saveConfiguration()
        server.broadcastState()
        guard engineEnabled else { return }
        let chs = channels, bf = bufferFrames, eng = engine
        engineQueue.async { [weak self] in
            eng.syncChannels(chs, bufferFrames: bf)
            let errs = eng.channelErrors
            Task { @MainActor [weak self] in
                self?.channelErrors = errs
                self?.server.broadcastState()
            }
        }
    }

    public func addFXPlugin(_ plugin: AvailablePlugin, toChannelID channelID: String) {
        guard let idx = channels.firstIndex(where: { $0.id == channelID }) else { return }
        let slot = FXSlotModel(plugin: plugin, bypassed: false)
        channels[idx].fxSlots.append(slot)
        saveConfiguration()
        Task {
            _ = await engine.addPlugin(plugin, toChannel: channelID, slotID: slot.id)
            server.broadcastState()
        }
    }

    public func toggleFXSlotBypass(channelID: String, slotID: String) {
        guard let cIdx = channels.firstIndex(where: { $0.id == channelID }),
              let sIdx = channels[cIdx].fxSlots.firstIndex(where: { $0.id == slotID }) else { return }
        channels[cIdx].fxSlots[sIdx].bypassed.toggle()
        channelDidMutate(channels[cIdx])
    }

    public func removeFXSlot(channelID: String, slotID: String) {
        guard let cIdx = channels.firstIndex(where: { $0.id == channelID }) else { return }
        channels[cIdx].fxSlots.removeAll { $0.id == slotID }
        engine.removePlugin(slotID: slotID, fromChannel: channelID)
        saveConfiguration()
        server.broadcastState()
    }

    public func moveFXSlot(channelID: String, slotID: String, direction: Int) {
        guard let cIdx = channels.firstIndex(where: { $0.id == channelID }),
              let sIdx = channels[cIdx].fxSlots.firstIndex(where: { $0.id == slotID }) else { return }
        let target = sIdx + direction
        guard target >= 0, target < channels[cIdx].fxSlots.count else { return }
        let item = channels[cIdx].fxSlots.remove(at: sIdx)
        channels[cIdx].fxSlots.insert(item, at: target)
        let order = channels[cIdx].fxSlots.map { $0.id }
        engine.reorderPlugins(channelID: channelID, orderedSlotIDs: order)
        scheduleConfigurationSave()
        server.broadcastState()
    }

    public func openPluginUI(channelID: String, slotID: String) {
        engine.openPluginUI(channelID: channelID, slotID: slotID)
    }

    // MARK: - Voice Lab
    public func primaryHardwareChannel() -> ChannelModel? {
        if let sel = channels.first(where: { $0.id == selectedChannelID && $0.kind.isHardware }) {
            return sel
        }
        return channels.first(where: { $0.kind.isHardware })
    }

    public func toggleVoiceLabRecord() {
        if engine.voiceLab.isRecording {
            finishVoiceLabRecording()
        } else {
            let micID = primaryHardwareChannel()?.id ?? "mic-1"
            let sr = engine.activeSampleRate(forChannel: micID)
            voiceLabStatusMessage = nil
            voiceLabPlaying = false
            voiceLabTelemetry.recordProgress = 0
            voiceLabTelemetry.recordElapsedSeconds = 0
            voiceLabTelemetry.liveRawWaveform = []
            voiceLabTelemetry.liveProcWaveform = []
            engine.voiceLab.startRecording(durationSeconds: voiceLabDurationSeconds, sampleRate: sr)
            isVoiceLabRecording = true
            voiceLabProgress = 0
        }
    }

    private func finishVoiceLabRecording() {
        isVoiceLabRecording = false
        voiceLabProgress = 0
        voiceLabTelemetry.recordProgress = 0
        guard let captured = engine.voiceLab.stopRecording() else {
            voiceLabStatusMessage = "Recording too short — speak for at least 0.5s."
            return
        }
        guard let mic = primaryHardwareChannel() else { return }

        let inputUID: String
        let inputName: String
        let inputMode: String
        if case .hardwareInput(let uid, let mode) = mic.kind {
            inputUID = uid
            inputName = inputDevices.first { $0.uid == uid }?.name ?? "Unknown Input"
            inputMode = mode.rawValue
        } else {
            inputUID = ""
            inputName = mic.name
            inputMode = "App Tap"
        }

        let monitorName = outputDevices.first { $0.uid == monitorOutputUID }?.name ?? "Default"
        let hw = VoiceLabHardwareSnapshot(
            channelId: mic.id,
            channelName: mic.name,
            inputDeviceUID: inputUID,
            inputDeviceName: inputName,
            inputMode: inputMode,
            inputGainDb: mic.dsp.inputGainDb,
            monitorOutputUID: monitorOutputUID,
            monitorOutputName: monitorName,
            routing: VoiceLabRoutingSnapshot(
                monitorVolume: mic.monitorVolume,
                streamVolume: mic.streamVolume,
                micFXVolume: mic.micFXVolume,
                mutedMonitor: mic.mutedMonitor,
                mutedStream: mic.mutedStream,
                mutedMicFX: mic.mutedMicFX,
                driverLoaded: driverLoaded,
                monitorTapMode: mic.monitorTapMode.rawValue
            )
        )
        let dspSnap = VoiceLabDSPSnapshot(
            activePresetName: activePresetName,
            bypassAll: mic.dsp.bypassAll,
            voiceIsolationEnabled: mic.voiceIsolationEnabled,
            voiceIsolationStrength: mic.voiceIsolationStrength,
            settings: mic.dsp
        )
        let plugins = engine.capturePluginChainSnapshots(forChannel: mic.id)
        let bf = bufferFrames

        cachedTakeARawL = captured.rawL
        cachedTakeARawR = captured.rawR
        cachedTakeASampleRate = captured.sampleRate
        voiceLabRawWaveform = VoiceLabWaveform.buildEnvelope(left: captured.rawL, right: captured.rawR, buckets: 240)
        voiceLabProcWaveform = VoiceLabWaveform.buildEnvelope(left: captured.procL, right: captured.procR, buckets: 240)
        engine.voiceLab.prepareAuditionEngine(sampleRate: sampleRate, dsp: voiceLabAuditionDSP)
        engine.voiceLab.loadPlaybackTakeA(
            rawL: captured.rawL, rawR: captured.rawR,
            procL: captured.procL, procR: captured.procR,
            sourceSampleRate: captured.sampleRate,
            playbackSampleRate: sampleRate
        )
        scheduleAuditionRender(runANEPass: voiceLabAuditionANEEnabled)

        do {
            let take = try voiceLabStore.saveTake(
                audio: captured,
                hardware: hw,
                dsp: dspSnap,
                plugins: plugins,
                bufferFrames: bf
            )
            if preferences.voiceLabMaxTakes > 0 {
                voiceLabStore.enforceRetention(maxTakes: preferences.voiceLabMaxTakes)
                voiceLabTakes = voiceLabStore.loadAllTakes()
            } else {
                voiceLabTakes.insert(take, at: 0)
            }
            selectedTakeID = take.id
            voiceLabStatusMessage = nil
        } catch {
            voiceLabStatusMessage = "Failed to save take: \(error.localizedDescription)"
        }
    }

    public func selectVoiceLabTake(_ take: VoiceLabTake) {
        selectedTakeID = take.id
        if compareTakeID == take.id {
            compareTakeID = nil
            engine.voiceLab.clearPlaybackTakeB()
        }
        loadTakeIntoPlaybackSlotA(take)
    }

    private func loadTakeIntoPlaybackSlotA(_ take: VoiceLabTake) {
        do {
            let (raw, proc) = try voiceLabStore.loadAudio(for: take)
            cachedTakeARawL = raw.left
            cachedTakeARawR = raw.right
            cachedTakeASampleRate = raw.sampleRate
            voiceLabRawWaveform = VoiceLabWaveform.buildEnvelope(left: raw.left, right: raw.right, buckets: 240)
            voiceLabProcWaveform = VoiceLabWaveform.buildEnvelope(left: proc.left, right: proc.right, buckets: 240)
            engine.voiceLab.prepareAuditionEngine(sampleRate: sampleRate, dsp: voiceLabAuditionDSP)
            engine.voiceLab.loadPlaybackTakeA(
                rawL: raw.left, rawR: raw.right,
                procL: proc.left, procR: proc.right,
                sourceSampleRate: raw.sampleRate,
                playbackSampleRate: sampleRate
            )
            voiceLabAuditionANEUnavailable = false
            scheduleAuditionRender(runANEPass: voiceLabAuditionANEEnabled)
            voiceLabStatusMessage = nil
        } catch {
            voiceLabStatusMessage = "Could not load take audio: \(error.localizedDescription)"
        }
    }

    public func toggleCompareTake(_ take: VoiceLabTake) {
        if compareTakeID == take.id {
            compareTakeID = nil
            engine.voiceLab.clearPlaybackTakeB()
            if voiceLabPlaybackSlot == .takeBRaw || voiceLabPlaybackSlot == .takeBProcessed {
                voiceLabPlaybackSlot = .takeAProcessed
                voiceLabPlaying = engine.voiceLab.isPlaying
            }
            return
        }
        do {
            let (raw, proc) = try voiceLabStore.loadAudio(for: take)
            engine.voiceLab.loadPlaybackTakeB(rawL: raw.left, rawR: raw.right, procL: proc.left, procR: proc.right)
            compareTakeID = take.id
            voiceLabStatusMessage = nil
        } catch {
            voiceLabStatusMessage = "Could not load Take B: \(error.localizedDescription)"
        }
    }

    public func playOrSwitchVoiceLab(slot: VoiceLabRecorder.PlaybackSlot) {
        if engine.voiceLab.isPlaying {
            if engine.voiceLab.currentPlaybackSlot == slot {
                engine.voiceLab.stopPlayback()
                voiceLabPlaying = false
                voiceLabPlaybackProgress = 0
                voiceLabTelemetry.playbackProgress = 0
            } else {
                voiceLabPlaybackSlot = slot
                engine.voiceLab.switchPlaybackSlot(slot)
            }
        } else {
            if slot == .takeAAudition {
                engine.voiceLab.prepareAuditionEngine(sampleRate: sampleRate, dsp: voiceLabAuditionDSP)
            }
            voiceLabPlaybackSlot = slot
            engine.voiceLab.startPlayback(slot: slot)
            voiceLabPlaying = engine.voiceLab.isPlaying
        }
    }

    public func switchVoiceLabSlotLive(_ slot: VoiceLabRecorder.PlaybackSlot) {
        voiceLabPlaybackSlot = slot
        if slot == .takeAAudition {
            engine.voiceLab.prepareAuditionEngine(sampleRate: sampleRate, dsp: voiceLabAuditionDSP)
        }
        if engine.voiceLab.isPlaying {
            engine.voiceLab.switchPlaybackSlot(slot)
        }
    }

    public func seekVoiceLab(toFraction fraction: Double) {
        let clamped = max(0.0, min(0.9999, fraction))
        engine.voiceLab.seek(toFraction: clamped)
        voiceLabTelemetry.playbackProgress = clamped
    }

    public func setVoiceLabLoop(_ enabled: Bool) {
        voiceLabLoopEnabled = enabled
        engine.voiceLab.loopEnabled = enabled
    }

    public func setVoiceLabLoopRange(start: Double, end: Double) {
        let s = max(0.0, min(0.99, start))
        let e = max(s + 0.01, min(1.0, end))
        voiceLabLoopStart = s
        voiceLabLoopEnd = e
        engine.voiceLab.setLoopRange(start: s, end: e)
    }

    public func selectAuditionPreset(_ preset: VoicePreset) {
        voiceLabAuditionPresetName = preset.name
        voiceLabAuditionDSP = preset.dsp
        voiceLabAuditionANEEnabled = preset.voiceIsolation
        voiceLabAuditionANEStrength = preset.voiceIsolationStrength
        voiceLabAuditionANEUnavailable = false
        engine.voiceLab.updateAuditionDSP(preset.dsp, crossfade: true)
        scheduleAuditionRender(runANEPass: preset.voiceIsolation)
    }

    public func updateAuditionDSP(
        _ dsp: DSPSettingsModel,
        voiceIsolationEnabled: Bool? = nil,
        voiceIsolationStrength: Float? = nil
    ) {
        var aneChanged = false
        voiceLabAuditionDSP = dsp
        if let en = voiceIsolationEnabled, en != voiceLabAuditionANEEnabled {
            voiceLabAuditionANEEnabled = en
            aneChanged = true
        }
        if let st = voiceIsolationStrength, abs(st - voiceLabAuditionANEStrength) > 0.001 {
            voiceLabAuditionANEStrength = st
            aneChanged = true
        }
        engine.voiceLab.updateAuditionDSP(dsp, crossfade: false)
        scheduleAuditionRender(runANEPass: aneChanged && voiceLabAuditionANEEnabled)
    }

    private func scheduleAuditionRender(runANEPass: Bool) {
        let rawL = cachedTakeARawL
        let rawR = cachedTakeARawR
        let sr = cachedTakeASampleRate > 8000 ? cachedTakeASampleRate : sampleRate
        let dsp = voiceLabAuditionDSP
        let aneEnabled = voiceLabAuditionANEEnabled
        let aneStrength = voiceLabAuditionANEStrength

        guard !rawL.isEmpty else {
            voiceLabAuditionWaveform = []
            voiceLabAuditionMetrics = nil
            return
        }

        if !aneEnabled {
            auditionANETask?.cancel()
            voiceLabAuditionANERendering = false
            voiceLabAuditionANEUnavailable = false
            cachedANEKey = nil
            engine.voiceLab.setAuditionIsolatedRaw(left: nil, right: nil)
        } else if runANEPass {
            let takeKey = selectedTakeID ?? "live"
            let aneKey = "\(takeKey)|\(Int(sr.rounded()))|\(Int((aneStrength * 100).rounded()))"
            if cachedANEKey != aneKey {
                auditionANETask?.cancel()
                voiceLabAuditionANERendering = true
                let expectedTakeID = selectedTakeID
                auditionANETask = Task { [weak self] in
                    let isoOut = await VoiceLabAuditionRenderer.renderVoiceIsolationPass(
                        rawL: rawL, rawR: rawR, sampleRate: sr, strength: aneStrength
                    )
                    guard !Task.isCancelled, let self = self else { return }
                    await MainActor.run {
                        guard self.selectedTakeID == expectedTakeID else { return }
                        self.voiceLabAuditionANERendering = false
                        if let iso = isoOut {
                            self.cachedANEKey = aneKey
                            self.voiceLabAuditionANEUnavailable = false
                            let resampledL = VoiceLabWaveform.resampleLinear(iso.left, fromRate: sr, toRate: self.sampleRate)
                            let resampledR = VoiceLabWaveform.resampleLinear(iso.right, fromRate: sr, toRate: self.sampleRate)
                            self.engine.voiceLab.setAuditionIsolatedRaw(left: resampledL, right: resampledR)
                        } else {
                            self.cachedANEKey = nil
                            self.voiceLabAuditionANEUnavailable = true
                            self.engine.voiceLab.setAuditionIsolatedRaw(left: nil, right: nil)
                        }
                    }
                }
            }
        }

        let expectedTakeID = selectedTakeID
        auditionRenderTask?.cancel()
        auditionRenderTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            let res = await Task.detached(priority: .userInitiated) {
                VoiceLabAuditionRenderer.renderAudition(
                    rawL: rawL, rawR: rawR, sampleRate: sr, dsp: dsp, buckets: 240, anesApplied: aneEnabled
                )
            }.value
            guard !Task.isCancelled, let self = self else { return }
            await MainActor.run {
                guard self.selectedTakeID == expectedTakeID else { return }
                self.voiceLabAuditionWaveform = res.waveform
                self.voiceLabAuditionMetrics = res.metrics
            }
        }
    }

    public func applyAuditionToLiveMic(channelID: String? = nil) {
        let target: ChannelModel?
        if let cid = channelID, let explicit = channels.first(where: { $0.id == cid && $0.kind.isHardware }) {
            target = explicit
        } else {
            target = primaryHardwareChannel()
        }
        guard let ch = target, ch.kind.isHardware, let idx = channels.firstIndex(where: { $0.id == ch.id }) else {
            voiceLabStatusMessage = "Add a hardware mic channel to apply audition settings."
            return
        }

        liveMicUndoSnapshot = LiveMicUndoSnapshot(
            channelID: ch.id,
            dsp: ch.dsp,
            voiceIsolationEnabled: ch.voiceIsolationEnabled,
            voiceIsolationStrength: ch.voiceIsolationStrength,
            presetName: ch.presetName ?? activePresetName
        )
        canUndoLiveMicApply = true

        // Preserve faders, mutes, plugins, and monitorTapMode!
        channels[idx].dsp = voiceLabAuditionDSP
        channels[idx].presetName = voiceLabAuditionPresetName
        channels[idx].voiceIsolationEnabled = voiceLabAuditionANEEnabled
        channels[idx].voiceIsolationStrength = voiceLabAuditionANEStrength
        activePresetName = voiceLabAuditionPresetName
        channelDidMutate(channels[idx])
        voiceLabStatusMessage = "Applied '\(voiceLabAuditionPresetName)' to \(ch.name)."
    }

    public func undoApplyAuditionToLiveMic() {
        guard let snap = liveMicUndoSnapshot,
              let idx = channels.firstIndex(where: { $0.id == snap.channelID }) else { return }
        channels[idx].dsp = snap.dsp
        channels[idx].presetName = snap.presetName
        channels[idx].voiceIsolationEnabled = snap.voiceIsolationEnabled
        channels[idx].voiceIsolationStrength = snap.voiceIsolationStrength
        activePresetName = snap.presetName
        liveMicUndoSnapshot = nil
        canUndoLiveMicApply = false
        channelDidMutate(channels[idx])
        voiceLabStatusMessage = "Reverted live mic DSP to '\(snap.presetName)'."
    }

    public func updateVoiceLabTakeMetadata(id: String, label: String, notes: String) {
        do {
            if let updated = try voiceLabStore.updateTakeMetadata(id: id, label: label, notes: notes),
               let idx = voiceLabTakes.firstIndex(where: { $0.id == id }) {
                voiceLabTakes[idx] = updated
            }
        } catch {
            voiceLabStatusMessage = "Failed to update take: \(error.localizedDescription)"
        }
    }

    public func deleteVoiceLabTake(id: String) {
        do {
            try voiceLabStore.deleteTake(id: id)
            voiceLabTakes.removeAll { $0.id == id }
            if compareTakeID == id {
                compareTakeID = nil
                engine.voiceLab.clearPlaybackTakeB()
            }
            if selectedTakeID == id {
                selectedTakeID = voiceLabTakes.first?.id
                if let next = voiceLabTakes.first {
                    loadTakeIntoPlaybackSlotA(next)
                } else {
                    engine.voiceLab.stopPlayback()
                    voiceLabPlaying = false
                }
            }
        } catch {
            voiceLabStatusMessage = "Failed to delete take: \(error.localizedDescription)"
        }
    }

    public func restoreDSPFromTake(_ take: VoiceLabTake, toChannelID id: String) {
        guard let idx = channels.firstIndex(where: { $0.id == id }) else { return }
        channels[idx].dsp = take.snapshot.dsp.settings
        channels[idx].dsp.bypassAll = take.snapshot.dsp.bypassAll
        channels[idx].voiceIsolationEnabled = take.snapshot.dsp.voiceIsolationEnabled
        channels[idx].voiceIsolationStrength = take.snapshot.dsp.voiceIsolationStrength
        activePresetName = take.snapshot.dsp.activePresetName
        channelDidMutate(channels[idx])
        voiceLabStatusMessage = "Restored DSP from '\(take.snapshot.label)'."
    }

    public func revealTakeInFinder(_ take: VoiceLabTake) {
        NSWorkspace.shared.activateFileViewerSelecting([take.folderURL])
    }

    public func openRecordingsFolder() {
        try? voiceLabStore.ensureDirectory()
        NSWorkspace.shared.open(voiceLabStore.directory)
    }

    public func captureWindowSnapshot(name: String, captureSheet: Bool = false, width: CGFloat? = nil, height: CGFloat? = nil) -> URL? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let safeName = name.unicodeScalars.filter { allowed.contains($0) }.map(String.init).joined()
        guard !safeName.isEmpty else { return nil }
        guard let win = NSApp.windows.first(where: { $0.frame.width > 500 && $0.frame.height > 400 }) else {
            return nil
        }
        if !captureSheet, let w = width, let h = height, w > 0, h > 0 {
            let newFrame = NSRect(origin: win.frame.origin, size: NSSize(width: w, height: h))
            if abs(win.frame.width - w) > 0.5 || abs(win.frame.height - h) > 0.5 {
                win.setFrame(newFrame, display: true)
            }
        }
        let hostWin: NSWindow = (captureSheet ? win.attachedSheet : nil) ?? win
        guard let targetView = hostWin.contentView?.superview ?? hostWin.contentView else {
            return nil
        }
        hostWin.orderFrontRegardless()
        hostWin.displayIfNeeded()
        targetView.layoutSubtreeIfNeeded()

        let bounds = targetView.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = targetView.bitmapImageRepForCachingDisplay(in: bounds) else {
            return nil
        }
        targetView.cacheDisplay(in: bounds, to: rep)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            return nil
        }

        let dir = dataDirectory.appendingPathComponent("Snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let outURL = dir.appendingPathComponent("\(safeName).png")
        do {
            try pngData.write(to: outURL, options: .atomic)
            return outURL
        } catch {
            return nil
        }
    }

    public func copyTakePath(_ take: VoiceLabTake) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(take.folderURL.path, forType: .string)
    }

    // MARK: - 30fps Isolated Lock-Free Meter Polling (pauses when window is hidden!)
    private func startMeterLoop() {
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                let hasVisibleWindow = NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized && $0.frame.width > 200 }
                if hasVisibleWindow {
                    if self.isStudioPreview {
                        self.populateStudioPreviewMeters()
                    } else {
                        let snap = self.engine.readAllMeters()
                        self.meters.channelMeters = snap.channels
                        self.meters.busMeters = snap.buses
                        self.meters.cpuLoadPercent = self.engine.cpuLoadPercent
                        self.meters.xrunCount = self.engine.xrunCount
                    }
                }
                if self.wsClientsCount != self.server.connectedClients {
                    self.wsClientsCount = self.server.connectedClients
                }

                if self.isVoiceLabRecording {
                    let prog = self.engine.voiceLab.recordProgress
                    let elapsed = self.engine.voiceLab.recordElapsedSeconds
                    let wf = self.engine.voiceLab.liveRecordingWaveforms()
                    self.voiceLabTelemetry.recordProgress = prog
                    self.voiceLabTelemetry.recordElapsedSeconds = elapsed
                    self.voiceLabTelemetry.liveRawWaveform = wf.raw
                    self.voiceLabTelemetry.liveProcWaveform = wf.proc
                    if !self.engine.voiceLab.isRecording {
                        self.finishVoiceLabRecording()
                    }
                }
                if self.voiceLabPlaying {
                    self.voiceLabTelemetry.playbackProgress = self.engine.voiceLab.playbackProgress
                    if self.voiceLabPlaybackSlot == .takeAAudition {
                        let m = self.engine.voiceLab.auditionLiveMeters()
                        self.voiceLabTelemetry.auditionPeakDb = m.peakDb
                        self.voiceLabTelemetry.auditionLufs = m.lufs
                        self.voiceLabTelemetry.auditionGateGR = m.gateGR
                        self.voiceLabTelemetry.auditionDeesserGR = m.deesserGR
                        self.voiceLabTelemetry.auditionCompGR = m.compGR
                        self.voiceLabTelemetry.auditionLimiterGR = m.limiterGR
                    }
                    if !self.engine.voiceLab.isPlaying {
                        self.voiceLabPlaying = false
                        self.voiceLabTelemetry.playbackProgress = 0
                    }
                }
            }
        }
    }

    // MARK: - Studio Preview Live Telemetry (opt-in --studio-preview only)
    private func populateStudioPreviewMeters() {
        var micM = MeterData()
        micM.inputPeakL = -18.4
        micM.inputPeakR = -18.4
        micM.outputPeakL = -12.2
        micM.outputPeakR = -12.2
        micM.rmsL = -21.5
        micM.rmsR = -21.5
        micM.lufs = -18.2
        micM.gateGR = 4.2
        micM.compGR = 3.4
        micM.deesserGR = 1.6
        micM.limiterGR = 0.8
        let bins = max(1, MeterData().spectrum.count)
        let t = Date().timeIntervalSinceReferenceDate
        let pulse = Float(sin(t * 2.4) * 2.0)
        var spec = [Float](repeating: -82, count: bins)
        for i in 0..<bins {
            let f = Float(i) / Float(max(1, bins - 1))
            let lowBody: Float = expf(-powf((f - 0.22) / 0.14, 2)) * 46.0
            let midFormant: Float = expf(-powf((f - 0.50) / 0.18, 2)) * 42.0
            let air: Float = expf(-powf((f - 0.78) / 0.16, 2)) * 28.0
            let ripple = Float(sin(t * 3.1 + Double(i) * 0.45) * 2.2)
            let total: Float = -74.0 + lowBody + midFormant + air + pulse + ripple
            spec[i] = max(-86.0, min(-14.0, total))
        }
        micM.spectrum = spec

        var appM = MeterData()
        appM.inputPeakL = -28.0
        appM.inputPeakR = -27.2
        appM.outputPeakL = -30.5
        appM.outputPeakR = -29.8
        appM.rmsL = -34.0
        appM.rmsR = -33.4

        var chMap: [String: MeterData] = ["mic-1": micM]
        for ch in channels where !ch.kind.isHardware {
            chMap[ch.id] = (ch.id == "app-music") ? appM : MeterData()
        }
        meters.channelMeters = chMap
        meters.busMeters = [
            .monitor: micM,
            .stream: micM,
            .micFX: micM
        ]
        meters.cpuLoadPercent = 0.13
        meters.xrunCount = 0
        voiceLabTelemetry.auditionPeakDb = -12.4
        voiceLabTelemetry.auditionLufs = -16.8
        voiceLabTelemetry.auditionGateGR = 4.2
        voiceLabTelemetry.auditionDeesserGR = 1.6
        voiceLabTelemetry.auditionCompGR = 3.4
        voiceLabTelemetry.auditionLimiterGR = 0.8
    }

    // MARK: - Persistence
    public func saveConfiguration() {
        // Pull latest live AU/VST3 serialized plugin states before persisting config.json
        for cIdx in channels.indices {
            let liveStates = engine.capturePluginStates(forChannel: channels[cIdx].id)
            guard !liveStates.isEmpty else { continue }
            for sIdx in channels[cIdx].fxSlots.indices {
                let slotID = channels[cIdx].fxSlots[sIdx].id
                if let b64 = liveStates[slotID] {
                    channels[cIdx].fxSlots[sIdx].stateBase64 = b64
                }
            }
        }

        let cfg = AppConfiguration(
            channels: channels,
            monitorOutputUID: monitorOutputUID,
            bufferFrames: bufferFrames,
            sampleRate: sampleRate,
            monitorMasterVolume: monitorMasterVolume,
            streamMasterVolume: streamMasterVolume,
            micFXMasterVolume: micFXMasterVolume,
            monitorMasterMuted: monitorMasterMuted,
            streamMasterMuted: streamMasterMuted,
            micFXMasterMuted: micFXMasterMuted,
            apiPort: apiPort,
            activePresetName: activePresetName,
            customPresets: customPresets,
            preferences: preferences
        )
        if let data = try? JSONEncoder().encode(cfg) {
            try? data.write(to: configURL, options: .atomic)
        }
    }

    private func loadConfiguration() -> Bool {
        guard let data = try? Data(contentsOf: configURL),
              let cfg = try? JSONDecoder().decode(AppConfiguration.self, from: data),
              !cfg.channels.isEmpty else { return false }
        channels = cfg.channels
        selectedChannelID = cfg.channels.first(where: { $0.kind.isHardware })?.id ?? cfg.channels[0].id
        monitorOutputUID = cfg.monitorOutputUID
        bufferFrames = cfg.bufferFrames
        sampleRate = cfg.sampleRate
        monitorMasterVolume = cfg.monitorMasterVolume
        streamMasterVolume = cfg.streamMasterVolume
        micFXMasterVolume = cfg.micFXMasterVolume
        monitorMasterMuted = cfg.monitorMasterMuted
        streamMasterMuted = cfg.streamMasterMuted
        micFXMasterMuted = cfg.micFXMasterMuted
        apiPort = cfg.apiPort
        activePresetName = cfg.activePresetName
        customPresets = cfg.customPresets
        preferences = cfg.preferences
        return true
    }

    // MARK: - Local Control API & Freedeck Bridge
    private func startControlServer() {
        server.mcpAuthToken = mcpToken
        server.requireMCPAuth = true
        server.onGetState = { [weak self] in
            var snapshot: [String: Any] = [:]
            let sem = DispatchSemaphore(value: 0)
            DispatchQueue.main.async {
                snapshot = self?.buildAPISnapshot() ?? [:]
                sem.signal()
            }
            sem.wait()
            return snapshot
        }

        server.onAction = { [weak self] payload in
            var result: [String: Any] = ["ok": false]
            let sem = DispatchSemaphore(value: 0)
            DispatchQueue.main.async {
                result = self?.handleAPIAction(payload) ?? ["ok": false]
                sem.signal()
            }
            sem.wait()
            return result
        }

        server.onGetVoiceLabRecordings = { [weak self] in
            var result: [String: Any] = ["count": 0, "recordings": []]
            let sem = DispatchSemaphore(value: 0)
            DispatchQueue.main.async {
                result = self?.buildVoiceLabListResponse() ?? ["count": 0, "recordings": []]
                sem.signal()
            }
            sem.wait()
            return result
        }

        server.onGetVoiceLabRecordingById = { [weak self] id in
            var result: [String: Any]?
            let sem = DispatchSemaphore(value: 0)
            DispatchQueue.main.async {
                result = self?.buildVoiceLabDetailResponse(id: id)
                sem.signal()
            }
            sem.wait()
            return result
        }

        server.onGetMCPInfo = { [weak self] in
            let port = self?.apiPort ?? VoxCoreStorage.defaultControlPort
            return [
                "name": "powerwave",
                "version": VoxCoreStorage.appVersion,
                "protocol": "mcp-streamable-http",
                "endpoint": "http://127.0.0.1:\(port)/mcp",
                "toolCount": VoxCoreMCPServer.toolCount,
                "mcpAuthRequired": true,
                "mcpTokenPath": self?.mcpTokenURL.path ?? VoxCoreStorage.mcpTokenURL().path
            ]
        }

        server.onMCPRequest = { [weak self] body in
            guard let self = self else { return nil }
            return await VoxCoreMCPServer.handleRequest(state: self, body: body)
        }
        server.start()
    }

    public func buildVoiceLabListResponse() -> [String: Any] {
        let takes = voiceLabStore.loadAllTakes()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let iso = ISO8601DateFormatter()
        let items: [[String: Any]] = takes.map { take in
            let s = take.snapshot
            let metricsObj = (try? enc.encode(s.metrics)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [:]
            return [
                "id": s.id,
                "folderPath": take.folderURL.path,
                "rawWavPath": take.rawWavURL.path,
                "processedWavPath": take.processedWavURL.path,
                "snapshotPath": take.snapshotURL.path,
                "createdAt": iso.string(from: s.createdAt),
                "label": s.label,
                "notes": s.notes,
                "durationSeconds": s.durationSeconds,
                "presetName": s.dsp.activePresetName,
                "pluginCount": s.plugins.count,
                "voiceIsolationEnabled": s.dsp.voiceIsolationEnabled,
                "metrics": metricsObj
            ]
        }
        return [
            "recordingsDir": voiceLabStore.directory.path,
            "count": items.count,
            "recordings": items
        ]
    }

    public func buildVoiceLabDetailResponse(id: String) -> [String: Any]? {
        guard let take = voiceLabStore.loadTake(id: id) else { return nil }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(take.snapshot),
              let snapObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return [
            "id": take.id,
            "folderPath": take.folderURL.path,
            "rawWavPath": take.rawWavURL.path,
            "processedWavPath": take.processedWavURL.path,
            "snapshotPath": take.snapshotURL.path,
            "snapshot": snapObj
        ]
    }

    public func buildAPISnapshot() -> [String: Any] {
        let monName = outputDevices.first { $0.uid == monitorOutputUID }?.name ?? "Default"
        let liveMeters = engine.readAllMeters()
        let statuses = engine.channelRuntimeStatuses()
        return [
            "app": "PowerWave",
            "version": VoxCoreStorage.appVersion,
            "buildCommit": VoxCoreStorage.gitCommit,
            "isDevBuild": VoxCoreStorage.isDevBuild,
            "mcpEndpoint": "http://127.0.0.1:\(apiPort)/mcp",
            "mcpToolCount": VoxCoreMCPServer.toolCount,
            "mcpAuthRequired": true,
            "mcpTokenPath": mcpTokenURL.path,
            "recordingsDir": voiceLabStore.directory.path,
            "voiceLabTakeCount": voiceLabTakes.count,
            "selectedTab": selectedWorkspaceTab.rawValue,
            "voiceLabAuditionPreset": voiceLabAuditionPresetName,
            "voiceLabLooping": voiceLabLoopEnabled,
            "activePreset": activePresetName,
            "onboardingCompleted": preferences.onboardingCompleted,
            "presets": allPresets().map { $0.name },
            "driverLoaded": driverLoaded,
            "driverStatus": driverStatusSummary(),
            "sampleRate": sampleRate,
            "bufferFrames": bufferFrames,
            "latencyMs": latencyMs,
            "cpuLoadPercent": engine.cpuLoadPercent,
            "isMonitorRunning": engine.isMonitorRunning,
            "isMicFXDriverConnected": engine.isMicFXDriverConnected,
            "isStreamDriverConnected": engine.isStreamDriverConnected,
            "channelErrors": channelErrors,
            "monitorOutputUID": monitorOutputUID,
            "monitorOutputName": monName,
            "masters": [
                "monitor": ["volume": monitorMasterVolume, "muted": monitorMasterMuted, "peakDb": liveMeters.buses[.monitor]?.outputPeakL ?? -96],
                "stream":  ["volume": streamMasterVolume,  "muted": streamMasterMuted,  "peakDb": liveMeters.buses[.stream]?.outputPeakL ?? -96],
                "micFX":   ["volume": micFXMasterVolume,   "muted": micFXMasterMuted,   "peakDb": liveMeters.buses[.micFX]?.outputPeakL ?? -96]
            ],
            "channels": channels.map { ch -> [String: Any] in
                let m = liveMeters.channels[ch.id] ?? MeterData()
                let st = statuses[ch.id]
                var dict: [String: Any] = [
                    "id": ch.id,
                    "name": ch.name,
                    "isHardware": ch.kind.isHardware,
                    "monitorTapMode": ch.monitorTapMode.rawValue,
                    "monitorVolume": ch.monitorVolume,
                    "monitorGainDb": ch.gainDb(for: .monitor),
                    "streamVolume": ch.streamVolume,
                    "streamGainDb": ch.gainDb(for: .stream),
                    "micFXVolume": ch.micFXVolume,
                    "linkMonitorStream": ch.linkMonitorStream,
                    "linkOffsetDb": ch.linkOffsetDb,
                    "mutedMonitor": ch.mutedMonitor,
                    "mutedStream": ch.mutedStream,
                    "mutedMicFX": ch.mutedMicFX,
                    "solo": ch.solo,
                    "inputGainDb": ch.dsp.inputGainDb,
                    "dspBypassed": ch.dsp.bypassAll,
                    "voiceIsolationEnabled": ch.voiceIsolationEnabled,
                    "voiceIsolationStrength": ch.voiceIsolationStrength,
                    "fxCount": ch.fxSlots.count,
                    "sourceRunning": st?.sourceRunning ?? false,
                    "ioCallbacks": st?.ioCallbacks ?? 0,
                    "activeBufferFrames": st?.activeBufferFrames ?? 0,
                    "monitorUnderruns": st?.monitorUnderruns ?? 0,
                    "monitorOverruns": st?.monitorOverruns ?? 0,
                    "micFXUnderruns": st?.micFXUnderruns ?? 0,
                    "micFXOverruns": st?.micFXOverruns ?? 0,
                    "streamUnderruns": st?.streamUnderruns ?? 0,
                    "streamOverruns": st?.streamOverruns ?? 0,
                    "latency": buildLatencyBreakdownDict(for: ch),
                    "inputPeakDb": m.inputPeakL,
                    "outputPeakDb": m.outputPeakL,
                    "rmsDb": m.rmsL,
                    "lufs": m.lufs
                ]
                if ch.kind.isHardware {
                    dict["micProfileId"] = ch.micProfileID as Any
                    dict["interfaceProfileId"] = ch.interfaceProfileID as Any
                    if let activeIface = activeInterfaceProfile(for: ch) {
                        dict["activeInterface"] = [
                            "id": activeIface.id,
                            "displayName": activeIface.displayName,
                            "shortName": activeIface.shortName,
                            "brand": activeIface.brand,
                            "imageName": activeIface.imageName,
                            "manualOverride": ch.interfaceProfileID != nil
                        ]
                    }
                    if let det = detectedHardware(for: ch) {
                        dict["detectedHardware"] = det.toDictionary()
                    }
                } else {
                    let apps = ch.kind.tappedApps
                    dict["bundleIDs"] = apps.map(\.bundleID)
                    dict["apps"] = apps.map { ["bundleID": $0.bundleID, "appName": $0.appName] }
                    if let first = apps.first { dict["bundleID"] = first.bundleID }
                }
                if let err = channelErrors[ch.id] {
                    dict["error"] = err
                }
                return dict
            }
        ]
    }

    private func handleAPIAction(_ payload: [String: Any]) -> [String: Any] {
        guard let action = payload["action"] as? String else {
            return ["ok": false, "error": "Missing action"]
        }

        func resolveChannelIndex() -> Int? {
            if let cid = payload["channelId"] as? String {
                if let idx = channels.firstIndex(where: { $0.id == cid || $0.name.caseInsensitiveCompare(cid) == .orderedSame }) {
                    return idx
                }
            }
            return channels.isEmpty ? nil : 0
        }

        switch action {
        case "toggle_mute":
            guard let idx = resolveChannelIndex() else { return ["ok": false] }
            let busStr = (payload["bus"] as? String) ?? "micFX"
            if busStr == "all" {
                let next = !channels[idx].mutedMicFX
                channels[idx].mutedMicFX = next
                channels[idx].mutedStream = next
            } else if let bus = BusID(rawValue: busStr) {
                channels[idx].setMuted(!channels[idx].isMuted(for: bus), for: bus)
            }
            channelDidMutate(channels[idx])
            return ["ok": true, "state": buildAPISnapshot()]

        case "set_volume":
            guard let idx = resolveChannelIndex() else { return ["ok": false] }
            let busStr = (payload["bus"] as? String) ?? "monitor"
            let bus = BusID(rawValue: busStr) ?? .monitor
            if let vol = payload["volume"] as? Double {
                channels[idx].setVolume(Float(vol), for: bus)
            } else if let delta = payload["delta"] as? Double {
                channels[idx].setVolume(channels[idx].volume(for: bus) + Float(delta), for: bus)
            }
            channelDidMutate(channels[idx])
            return ["ok": true, "state": buildAPISnapshot()]

        case "set_input_gain":
            guard let idx = resolveChannelIndex() else { return ["ok": false] }
            if let g = payload["gainDb"] as? Double {
                channels[idx].dsp.inputGainDb = max(-12, min(24, Float(g)))
            } else if let d = payload["deltaDb"] as? Double {
                channels[idx].dsp.inputGainDb = max(-12, min(24, channels[idx].dsp.inputGainDb + Float(d)))
            }
            channelDidMutate(channels[idx])
            return ["ok": true, "state": buildAPISnapshot()]

        case "toggle_voice_isolation":
            guard let idx = resolveChannelIndex() else { return ["ok": false] }
            channels[idx].voiceIsolationEnabled.toggle()
            channelDidMutate(channels[idx])
            return ["ok": true, "state": buildAPISnapshot()]

        case "set_voice_isolation_strength":
            guard let idx = resolveChannelIndex() else { return ["ok": false] }
            if let s = payload["strength"] as? Double {
                channels[idx].voiceIsolationStrength = max(0.0, min(1.0, Float(s)))
            } else if let d = payload["delta"] as? Double {
                channels[idx].voiceIsolationStrength = max(0.0, min(1.0, channels[idx].voiceIsolationStrength + Float(d)))
            }
            channelDidMutate(channels[idx])
            return ["ok": true, "state": buildAPISnapshot()]

        case "toggle_dsp_bypass":
            guard let idx = resolveChannelIndex() else { return ["ok": false] }
            channels[idx].dsp.bypassAll.toggle()
            channelDidMutate(channels[idx])
            return ["ok": true, "state": buildAPISnapshot()]

        case "apply_preset":
            guard let idx = resolveChannelIndex() else { return ["ok": false] }
            let target = (payload["preset"] as? String) ?? "next"
            if target == "next" {
                let curIdx = SM7BPresets.all.firstIndex { $0.name == activePresetName } ?? 0
                let next = SM7BPresets.all[(curIdx + 1) % SM7BPresets.all.count]
                applyPreset(next, toChannelID: channels[idx].id)
            } else if let p = SM7BPresets.preset(named: target) {
                applyPreset(p, toChannelID: channels[idx].id)
            }
            return ["ok": true, "state": buildAPISnapshot()]

        case "cycle_monitor_output":
            refreshDevices()
            guard !outputDevices.isEmpty else { return ["ok": false] }
            let cur = outputDevices.firstIndex { $0.uid == monitorOutputUID } ?? 0
            let next = outputDevices[(cur + 1) % outputDevices.count]
            setMonitorOutput(next.uid)
            return ["ok": true, "state": buildAPISnapshot()]

        case "toggle_master_mute":
            let busStr = (payload["bus"] as? String) ?? "monitor"
            switch BusID(rawValue: busStr) ?? .monitor {
            case .monitor: monitorMasterMuted.toggle()
            case .stream:  streamMasterMuted.toggle()
            case .micFX:   micFXMasterMuted.toggle()
            }
            mastersDidMutate()
            return ["ok": true, "state": buildAPISnapshot()]

        case "refresh_devices":
            refreshDevicesAndReconnect()
            return ["ok": true, "state": buildAPISnapshot()]

        case "set_buffer_frames":
            if let frames = payload["bufferFrames"] as? Int, [32, 64, 128, 256, 512].contains(frames) {
                setBufferFrames(UInt32(frames))
                return ["ok": true, "state": buildAPISnapshot()]
            }
            return ["ok": false, "error": "Invalid bufferFrames (expected 32, 64, 128, 256, or 512)"]

        case "set_monitor_tap_mode":
            guard let idx = resolveChannelIndex() else { return ["ok": false] }
            guard let modeStr = payload["mode"] as? String,
                  let mode = MonitorTapMode(rawValue: modeStr) else {
                return ["ok": false, "error": "Invalid mode (expected raw, dspOnly, lowLatencyPlugins, or full)"]
            }
            channels[idx].monitorTapMode = mode
            channelDidMutate(channels[idx])
            return ["ok": true, "state": buildAPISnapshot()]

        case "set_monitor_gain_db":
            guard let idx = resolveChannelIndex() else { return ["ok": false] }
            guard let db = payload["gainDb"] as? Double else {
                return ["ok": false, "error": "Missing gainDb"]
            }
            channels[idx].setVolumeIndependent(ChannelModel.dbToLinear(Float(db)), for: .monitor)
            channelDidMutate(channels[idx])
            return ["ok": true, "state": buildAPISnapshot()]

        case "select_tab":
            guard let tabStr = payload["tab"] as? String else {
                return ["ok": false, "error": "Missing tab"]
            }
            switch tabStr.lowercased() {
            case "studio", "tone", "chain": selectedWorkspaceTab = .studio
            case "voicelab", "voice_lab", "voice lab": selectedWorkspaceTab = .voiceLab
            default:
                return ["ok": false, "error": "Invalid tab (expected studio or voiceLab)"]
            }
            return ["ok": true, "state": buildAPISnapshot()]

        case "select_channel":
            guard let idx = resolveChannelIndex() else { return ["ok": false, "error": "Channel not found"] }
            selectedChannelID = channels[idx].id
            return ["ok": true, "channelId": selectedChannelID]

        case "set_mixer_width":
            if let mode = payload["width"] as? String, mode.lowercased() == "auto" {
                UserDefaults.standard.set(0.0, forKey: "powerwave.mixerDeckWidth")
                return ["ok": true, "width": 0.0, "mode": "auto"]
            }
            if let w = payload["width"] as? Double {
                let stored = w <= 0 ? 0.0 : w
                UserDefaults.standard.set(stored, forKey: "powerwave.mixerDeckWidth")
                return ["ok": true, "width": stored, "mode": stored == 0 ? "auto" : "manual"]
            }
            return ["ok": false, "error": "Expected numeric width or 'auto'"]

        case "set_studio_view":
            if payload.keys.contains("expandedStage") {
                if let stage = payload["expandedStage"] as? String {
                    let trimmed = stage.trimmingCharacters(in: .whitespacesAndNewlines)
                    expandedChainStageID = (trimmed.isEmpty || trimmed.lowercased() == "none") ? nil : trimmed
                } else {
                    expandedChainStageID = nil
                }
            }
            if let scrollTo = payload["scrollTo"] as? String {
                let trimmed = scrollTo.trimmingCharacters(in: .whitespacesAndNewlines)
                studioScrollTarget = trimmed.isEmpty ? nil : trimmed
                studioScrollRequestID += 1
            }
            return ["ok": true, "expandedStage": expandedChainStageID as Any, "scrollTo": studioScrollTarget as Any]

        case "set_sheet":
            let sheet = ((payload["sheet"] as? String) ?? "none").lowercased()
            if sheet == "none" {
                addAppPreselectedBundleIDs = []
                addAppPreselectedGroupName = ""
                addAppExcludedBundleIDs = []
                addAppOnlyWithIcons = false
            } else {
                if let ids = payload["bundleIds"] as? [String] {
                    addAppPreselectedBundleIDs = ids
                }
                if let grp = payload["groupName"] as? String {
                    addAppPreselectedGroupName = grp
                }
                if let excl = payload["excludeBundleIds"] as? [String] {
                    addAppExcludedBundleIDs = Set(excl.map { $0.lowercased() })
                }
                if let only = payload["onlyWithIcons"] as? Bool {
                    addAppOnlyWithIcons = only
                }
            }
            if let step = payload["step"] as? Int {
                onboardingStep = max(1, min(3, step))
            }
            if sheet == "settings", let tabStr = payload["tab"] as? String, let tab = SettingsTab.from(actionKey: tabStr) {
                selectedSettingsTab = tab
            }
            showSettings = (sheet == "settings")
            showFeedbackSheet = (sheet == "feedback" || sheet == "report")
            showMicPicker = (sheet == "micpicker" || sheet == "mics")
            showAddApp = (sheet == "addapp" || sheet == "apps")
            showOnboarding = (sheet == "onboarding" || sheet == "setup")
            return ["ok": true, "sheet": sheet, "onboardingStep": onboardingStep, "settingsTab": selectedSettingsTab.rawValue]

        case "capture_snapshot":
            let name = (payload["name"] as? String) ?? "snapshot"
            if let step = payload["step"] as? Int {
                onboardingStep = max(1, min(3, step))
            }
            if let sheet = (payload["sheet"] as? String)?.lowercased() {
                if sheet == "none" {
                    addAppPreselectedBundleIDs = []
                    addAppPreselectedGroupName = ""
                    addAppExcludedBundleIDs = []
                    addAppOnlyWithIcons = false
                } else {
                    if let ids = payload["bundleIds"] as? [String] {
                        addAppPreselectedBundleIDs = ids
                    }
                    if let grp = payload["groupName"] as? String {
                        addAppPreselectedGroupName = grp
                    }
                    if let excl = payload["excludeBundleIds"] as? [String] {
                        addAppExcludedBundleIDs = Set(excl.map { $0.lowercased() })
                    }
                    if let only = payload["onlyWithIcons"] as? Bool {
                        addAppOnlyWithIcons = only
                    }
                }
                if sheet == "settings", let tabStr = payload["tab"] as? String, let tab = SettingsTab.from(actionKey: tabStr) {
                    selectedSettingsTab = tab
                }
                showSettings = (sheet == "settings")
                showFeedbackSheet = (sheet == "feedback" || sheet == "report")
                showMicPicker = (sheet == "micpicker" || sheet == "mics")
                showAddApp = (sheet == "addapp" || sheet == "apps")
                showOnboarding = (sheet == "onboarding" || sheet == "setup")
            }
            let wantSheet = ((payload["target"] as? String)?.lowercased() == "sheet")
            let capWidth = (payload["width"] as? Double).map { CGFloat($0) }
            let capHeight = (payload["height"] as? Double).map { CGFloat($0) }
            guard let url = captureWindowSnapshot(name: name, captureSheet: wantSheet, width: capWidth, height: capHeight) else {
                return ["ok": false, "error": "Could not capture main window snapshot"]
            }
            return ["ok": true, "path": url.path]

        default:
            return ["ok": false, "error": "Unknown action \(action)"]
        }
    }
}

private struct LiveCPUPill: View {
    @ObservedObject var meters: MeterBus

    var body: some View {
        LabeledContent("DSP CPU") {
            Text(String(format: "%.1f%%", meters.cpuLoadPercent))
                .font(Theme.mono11)
                .foregroundColor(Theme.text0)
                .monospacedDigit()
        }
    }
}

private struct LiveXRunRow: View {
    @ObservedObject var meters: MeterBus

    var body: some View {
        LabeledContent("XRuns") {
            Text("\(meters.xrunCount)")
                .font(Theme.mono11)
                .foregroundColor(meters.xrunCount > 0 ? Theme.warning : Theme.text1)
                .monospacedDigit()
        }
    }
}

// MARK: - Main Frameless Liquid Glass Window
public struct MainConsoleView: View {
    @ObservedObject var state: AppState
    @AppStorage("powerwave.mixerDeckWidth") private var storedMixerDeckWidth: Double = 0
    @State private var showDiagnosticsPopover: Bool = false
    @State private var firstVisibleLaneIndex: Int = 0

    public init(state: AppState) {
        self.state = state
    }

    private var driverAttentionTooltip: String {
        switch state.driverStatus {
        case .updateAvailable(let inst, let bundled):
            return "Driver update available (v\(inst.display) → v\(bundled.display)) — open Settings"
        case .notInstalled:
            return "PowerWaveAudio driver not installed — open Settings"
        case .installedNotLoaded:
            return "PowerWaveAudio driver needs reload — open Settings"
        case .upToDate:
            return "Settings"
        }
    }

    private var formattedSampleRate: String {
        let khz = state.sampleRate / 1000.0
        if khz == floor(khz) { return "\(Int(khz)) kHz" }
        return String(format: "%.1f kHz", khz)
    }

    public var body: some View {
        VStack(spacing: 0) {
            unifiedGlassHeader

            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 0.75)

            // Main Split: Resizable Dual-Mix Mixer Deck + Right Workspace
            GeometryReader { geo in
                let laneCount = state.channels.count
                let bounds = MixerSplitLayout.deckBounds(windowWidth: geo.size.width, laneCount: laneCount)
                let activeDeckWidth: CGFloat = storedMixerDeckWidth > 0
                    ? min(bounds.upperBound, max(bounds.lowerBound, CGFloat(storedMixerDeckWidth)))
                    : MixerSplitLayout.autoDeckWidth(windowWidth: geo.size.width, laneCount: laneCount)
                let stripWidth = MixerSplitLayout.laneWidth(deckWidth: activeDeckWidth, laneCount: laneCount)

                HStack(spacing: 0) {
                    mixerDeck(deckWidth: activeDeckWidth, stripWidth: stripWidth)
                        .frame(width: activeDeckWidth)
                        .background(Theme.deckBg)
                        .focusEffectDisabled()

                    MixerSplitDivider(
                        activeWidth: activeDeckWidth,
                        windowWidth: geo.size.width,
                        laneCount: laneCount,
                        onDragWidth: { nextWidth in
                            storedMixerDeckWidth = Double(nextWidth)
                        },
                        onResetAuto: {
                            storedMixerDeckWidth = 0
                        }
                    )

                    rightWorkspace
                        .frame(minWidth: MixerSplitLayout.minWorkspaceWidth, maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.windowBg)
                }
            }
            .coordinateSpace(name: "powerwave-console")

            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 0.75)

            masterFooter
                .frame(height: 72)
                .background(Theme.deckBg)
                .focusEffectDisabled()
        }
        .tint(Theme.accent)
        .background(Theme.windowBg)
        .background(WindowTrafficLightAligner(headerHeight: 52).frame(width: 0, height: 0))
        .ignoresSafeArea(.container, edges: .top)
        .preferredColorScheme(.dark)
        .frame(minWidth: 1080, minHeight: 700)
        .sheet(isPresented: $state.showPluginBrowser) {
            PluginBrowserSheet(state: state, targetChannelID: state.selectedChannelID)
        }
        .sheet(isPresented: $state.showAddApp) {
            AddAppTapSheet(state: state)
        }
        .sheet(isPresented: $state.showSettings) {
            SettingsSheet(state: state)
        }
        .sheet(isPresented: $state.showFeedbackSheet) {
            if let store = state.glinkStore {
                GlinkReportSheet(store: store, includeDiagnosticsByDefault: false)
                    .preferredColorScheme(.dark)
            }
        }
        .sheet(isPresented: $state.showMicPicker) {
            MicPickerSheet(state: state, channelID: state.selectedChannelID)
        }
        .sheet(isPresented: $state.showOnboarding) {
            OnboardingWizardView(state: state)
        }
    }

    // MARK: - 56pt Frameless Liquid Glass Header

    private var unifiedGlassHeader: some View {
        ZStack {
            // Native frameless window drag handle spanning empty header space
            WindowDragArea()

            // Left & Right pinned groups so center tab switcher sits strictly centered
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Theme.accent)
                    Text("PowerWave")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.text0)
                    if VoxCoreStorage.isDevBuild {
                        VoxMetadataPill("DEV", fontSize: 9)
                    }
                }
                .padding(.leading, 84)

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        showDiagnosticsPopover.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            if !state.channelErrors.isEmpty {
                                Circle()
                                    .fill(Theme.warning)
                                    .frame(width: 6, height: 6)
                            }
                            Text("\(formattedSampleRate) · \(String(format: "%.1f ms", state.latencyMs))")
                                .font(Theme.mono11)
                                .foregroundColor(Theme.text1)
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .voxGlass(radius: 12)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .help("Audio engine diagnostics (sample rate, latency, CPU, XRuns)")
                    .popover(isPresented: $showDiagnosticsPopover, arrowEdge: .bottom) {
                        diagnosticsPopover
                    }

                    if let glinkStore = state.glinkStore {
                        GlinkBellButton(store: glinkStore, autoLoadStatus: !state.isStudioPreview)
                            .frame(width: 28, height: 26)
                            .background(Theme.controlSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .focusEffectDisabled()
                            .help("What's New and My Reports")
                    }

                    Button {
                        state.showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(Theme.text1)
                            .frame(width: 28, height: 26)
                            .background(Theme.controlSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(alignment: .topTrailing) {
                                if state.driverStatus.needsAttention {
                                    Circle()
                                        .fill(Theme.danger)
                                        .frame(width: 7, height: 7)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Theme.deckBg, lineWidth: 1.5)
                                        )
                                        .offset(x: 2, y: -2)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help(driverAttentionTooltip)
                }
                .padding(.trailing, 14)
            }

            // Dead-center Studio · Voice Lab Liquid Glass Tab Switcher
            VoxGlassGroup {
                HStack(spacing: 2) {
                    ForEach(WorkspaceTab.allCases) { tab in
                        let selected = state.selectedWorkspaceTab == tab
                        Button {
                            NSApp.keyWindow?.makeFirstResponder(nil)
                            state.selectedWorkspaceTab = tab
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                .foregroundColor(selected ? Theme.text0 : Theme.text1)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 5)
                                .background(
                                    selected ? Theme.controlSurface : Color.clear,
                                    in: Capsule()
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .contentShape(Capsule())
                        .help(tab == .studio ? "Studio — live spectrum, EQ, smart knobs & 8-stage DSP chain (⌘1)" : "Voice Lab — record takes, scrub waveforms & audition presets (⌘2)")
                    }
                }
                .padding(3)
                .voxGlass(radius: 18)
            }
        }
        .frame(height: 52)
        .focusEffectDisabled()
        .background(
            Rectangle()
                .fill(Theme.deckBg.opacity(0.86))
        )
    }

    private var diagnosticsPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Engine Diagnostics")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.text0)
            LiveCPUPill(meters: state.meters)
            LiveXRunRow(meters: state.meters)
            LabeledContent("Buffer") {
                Text("\(state.bufferFrames) frames")
                    .font(Theme.mono11)
                    .foregroundColor(Theme.text0)
            }
            LabeledContent("HAL Driver") {
                Text(state.driverStatus.needsUpdate ? "Update Available" : (state.driverLoaded ? "Live" : "Not Installed"))
                    .font(Theme.mono11)
                    .foregroundColor((state.driverLoaded && !state.driverStatus.needsUpdate) ? Theme.text1 : Theme.warning)
            }
            LabeledContent("Freedeck WS") {
                Text("\(state.wsClientsCount) connected")
                    .font(Theme.mono11)
                    .foregroundColor(Theme.text1)
            }
            if !state.channelErrors.isEmpty {
                Divider().overlay(Theme.hairline)
                ForEach(state.channelErrors.sorted(by: { $0.key < $1.key }), id: \.key) { k, v in
                    Text("\(k): \(v)")
                        .font(Theme.mono10)
                        .foregroundColor(Theme.amber)
                        .lineLimit(2)
                }
            }
            HStack {
                Button("Reconnect") {
                    state.refreshDevicesAndReconnect()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Re-enumerate CoreAudio devices and restart all input/output streams")
                Spacer()
                Button("Settings") {
                    showDiagnosticsPopover = false
                    state.showSettings = true
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.cyan)
                .controlSize(.small)
            }
            .padding(.top, 4)
        }
        .padding(14)
        .frame(width: 260)
        .background(Theme.raisedSurface)
    }

    // MARK: - Permanent Dual-Mix Channel Deck

    private func mixerDeck(deckWidth: CGFloat, stripWidth: CGFloat) -> some View {
        let totalLanes = state.channels.count
        let visibleCount = MixerSplitLayout.visibleLaneCount(deckWidth: deckWidth, laneCount: totalLanes)
        let hasOverflow = totalLanes > visibleCount
        let maxStart = max(0, totalLanes - visibleCount)

        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                // Compact 28pt Mixer Header with count pill, scroll chevrons, and 24x24 + button
                HStack(spacing: 6) {
                    Text("Mixer")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.text1)
                    VoxMetadataPill("\(totalLanes)", fontSize: 9)
                    Spacer()
                    if hasOverflow {
                        Button {
                            let target = max(0, min(maxStart, firstVisibleLaneIndex - 1))
                            firstVisibleLaneIndex = target
                            if state.channels.indices.contains(target) {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    proxy.scrollTo(state.channels[target].id, anchor: .leading)
                                }
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(firstVisibleLaneIndex > 0 ? Theme.text1 : Theme.text2.opacity(0.4))
                                .frame(width: 22, height: 22)
                                .background(Theme.controlSurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .disabled(firstVisibleLaneIndex <= 0)
                        .help("Previous channel lane")

                        Button {
                            let target = max(0, min(maxStart, firstVisibleLaneIndex + 1))
                            firstVisibleLaneIndex = target
                            if state.channels.indices.contains(target) {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    proxy.scrollTo(state.channels[target].id, anchor: .leading)
                                }
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(firstVisibleLaneIndex < maxStart ? Theme.text1 : Theme.text2.opacity(0.4))
                                .frame(width: 22, height: 22)
                                .background(Theme.controlSurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .disabled(firstVisibleLaneIndex >= maxStart)
                        .help("Next channel lane")
                    }
                    Button {
                        state.showAddApp = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Theme.text0)
                            .frame(width: 24, height: 24)
                            .background(Theme.controlSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help("Add a microphone or multi-app audio group channel")
                }
                .padding(.horizontal, 10)
                .frame(height: 28)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach($state.channels) { $ch in
                            let breakdown = state.engine.latencyBreakdown(forChannel: ch.id, channelModel: ch, bufferFramesOverride: state.bufferFrames)
                            ChannelStripView(
                                channel: $ch,
                                meters: state.meters,
                                isSelected: state.selectedChannelID == ch.id,
                                errorMessage: state.channelErrors[ch.id],
                                latencyMs: breakdown.monitorTotalMs,
                                skippedPlugins: breakdown.monitorSkippedPlugins,
                                stripWidth: stripWidth,
                                inputDevices: state.inputDevices,
                                onSelect: { state.selectedChannelID = ch.id },
                                onChange: { liveDrag in state.channelDidMutate(ch, liveDrag: liveDrag) },
                                onDelete: ch.kind.isHardware ? nil : { state.removeChannel(ch.id) },
                                onUpdateAppGroup: ch.kind.isHardware ? nil : { apps, newName in
                                    state.updateAppTapChannel(channelID: ch.id, apps: apps, name: newName)
                                },
                                onRename: { newName in state.renameChannel(ch.id, to: newName) },
                                onResetFaders: { state.resetChannelFaders(ch.id) },
                                onChangeMic: ch.kind.isHardware ? { state.showMicPicker = true } : nil
                            )
                            .id(ch.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
                }
                .clipped()
            }
            .onChange(of: state.selectedChannelID) { _, newID in
                if let idx = state.channels.firstIndex(where: { $0.id == newID }) {
                    firstVisibleLaneIndex = max(0, min(maxStart, idx))
                    withAnimation(.easeInOut(duration: 0.16)) {
                        proxy.scrollTo(newID, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - Right Workspace

    @ViewBuilder
    private var rightWorkspace: some View {
        if let idx = state.channels.firstIndex(where: { $0.id == state.selectedChannelID }) {
            switch state.selectedWorkspaceTab {
            case .studio:
                VoiceStudioView(
                    state: state,
                    channel: $state.channels[idx],
                    onOpenPluginBrowser: { state.showPluginBrowser = true }
                )
            case .voiceLab:
                VoiceLabHistoryView(state: state, channel: state.channels[idx])
            }
        } else {
            Text("Select a channel")
                .foregroundColor(Theme.text2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - 72pt Three-Bus Horizontal Master Footer

    private var masterFooter: some View {
        let monName = state.outputDevices.first { $0.uid == state.monitorOutputUID }?.name ?? "Default"
        return HStack(spacing: 0) {
            MasterBusFooterCell(
                title: "Monitor",
                subtitle: monName,
                icon: "headphones",
                accent: Theme.accent,
                active: state.isStudioPreview || state.engine.isMonitorRunning,
                bus: .monitor,
                volume: $state.monitorMasterVolume,
                muted: $state.monitorMasterMuted,
                meters: state.meters,
                onChange: { liveDrag in state.mastersDidMutate(liveDrag: liveDrag) },
                outputDevices: state.outputDevices,
                selectedOutputUID: state.monitorOutputUID,
                onSelectOutput: { state.setMonitorOutput($0) }
            )

            Rectangle().fill(Theme.hairline).frame(width: 0.75)

            MasterBusFooterCell(
                title: "Stream",
                subtitle: state.driverLoaded ? "PowerWave Stream" : "Driver Offline",
                icon: "dot.radiowaves.left.and.right",
                accent: Theme.metadata,
                active: state.driverLoaded,
                bus: .stream,
                volume: $state.streamMasterVolume,
                muted: $state.streamMasterMuted,
                meters: state.meters,
                onChange: { liveDrag in state.mastersDidMutate(liveDrag: liveDrag) }
            )

            Rectangle().fill(Theme.hairline).frame(width: 0.75)

            MasterBusFooterCell(
                title: "MicFX",
                subtitle: state.driverLoaded ? "PowerWave MicFX" : "Driver Offline",
                icon: "waveform.badge.mic",
                accent: Theme.text1,
                active: state.driverLoaded,
                bus: .micFX,
                volume: $state.micFXMasterVolume,
                muted: $state.micFXMasterMuted,
                meters: state.meters,
                onChange: { liveDrag in state.mastersDidMutate(liveDrag: liveDrag) }
            )
        }
    }
}
