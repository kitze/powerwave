import SwiftUI
import AppKit
import AVFoundation
import Combine

/// Dedicated high-frequency telemetry publisher so root AppState never triggers
/// full-tree SwiftUI rebuilds on meter ticks.
@MainActor
public final class MeterBus: ObservableObject {
    @Published public var channelMeters: [String: MeterData] = [:]
    @Published public var busMeters: [BusID: MeterData] = [:]
    @Published public var cpuLoadPercent: Double = 0
    @Published public var xrunCount: Int = 0
}

@MainActor
public final class AppState: ObservableObject {
    public let meters = MeterBus()

    @Published public var channels: [ChannelModel] = []
    @Published public var selectedChannelID: String = "mic-1"

    @Published public var inputDevices: [CoreAudioDeviceInfo] = []
    @Published public var outputDevices: [CoreAudioDeviceInfo] = []
    @Published public var monitorOutputUID: String = ""
    @Published public var bufferFrames: UInt32 = 128

    @Published public var monitorMasterVolume: Float = 1.0
    @Published public var streamMasterVolume: Float = 1.0
    @Published public var micFXMasterVolume: Float = 1.0
    @Published public var monitorMasterMuted: Bool = false
    @Published public var streamMasterMuted: Bool = false
    @Published public var micFXMasterMuted: Bool = false

    @Published public var channelErrors: [String: String] = [:]

    @Published public var availablePlugins: [AvailablePlugin] = []
    @Published public var activePresetName: String = "SM7B Broadcast"

    @Published public var driverLoaded: Bool = false
    @Published public var latencyMs: Double = 5.3
    @Published public var apiPort: UInt16 = 48955
    @Published public var wsClientsCount: Int = 0

    // UI sheet state
    @Published public var showPluginBrowser: Bool = false
    @Published public var showAddApp: Bool = false
    @Published public var showSettings: Bool = false

    // Voice Lab state
    @Published public var isVoiceLabRecording: Bool = false
    @Published public var voiceLabProgress: Double = 0
    @Published public var voiceLabReport: VoiceAnalysisReport? = nil
    @Published public var voiceLabPlaying: Bool = false
    @Published public var voiceLabPlayProcessed: Bool = true

    public let engine = VoxAudioEngine()
    private let engineQueue = DispatchQueue(label: "com.kitze.voxcore.engine.control", qos: .userInitiated)
    private let server = ControlServer(port: 48955)
    private var meterTimer: Timer?
    private var topologyDebounceWork: DispatchWorkItem?
    private var topologyFollowupWork: DispatchWorkItem?
    private var pendingForceReconnect: Bool = false
    private let configURL: URL

    public init() {
        let appSup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("VoxCore", isDirectory: true)
        try? FileManager.default.createDirectory(at: appSup, withIntermediateDirectories: true)
        self.configURL = appSup.appendingPathComponent("config.json")

        refreshDevices()
        availablePlugins = PluginScanner.scanAll()

        if !loadConfiguration() {
            setupDefaultWorkspace()
        }

        engine.onHardwareTopologyChanged = { [weak self] serviceRestarted in
            Task { @MainActor [weak self] in
                self?.scheduleHardwareTopologyReconnect(serviceRestarted: serviceRestarted)
            }
        }

        ensureMicrophonePermission()
        startControlServer()
        startMeterLoop()
        startEngine(forceRestart: true)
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
            accentHex: "#38BDF8"
        )
        mic.monitorVolume = 0.0 // Don't echo self in headphones by default (unmute/raise to self-monitor!)
        mic.mutedMonitor = true
        mic.streamVolume = 1.0
        mic.micFXVolume = 1.0
        mic.linkMonitorStream = false
        mic.dsp = broadcast.dsp

        // Pre-configure Kitze's Freedeck & Spotify channels (native macOS Process Taps!)
        var freedeck = ChannelModel(
            id: "app-freedeck",
            name: "Freedeck",
            kind: .appTap(bundleID: "com.kitze.freedeck", appName: "Freedeck"),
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
            kind: .appTap(bundleID: "com.spotify.client", appName: "Spotify"),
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
    }

    public func refreshDevicesAndReconnect() {
        refreshDevices()
        startEngine(forceRestart: true)
    }

    public func rescanPlugins() {
        availablePlugins = PluginScanner.scanAll()
    }

    public func startEngine(forceRestart: Bool = false) {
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
            let lat = eng.estimatedLatencyMs
            var errs = eng.channelErrors
            if micDenied {
                for ch in chs where ch.kind.isHardware {
                    errs[ch.id] = "Microphone permission denied in System Settings → Privacy & Security → Microphone"
                }
            }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.driverLoaded = loaded
                self.latencyMs = lat
                self.channelErrors = errs
                self.server.broadcastState()
            }
        }
    }

    public func channelDidMutate(_ ch: ChannelModel) {
        if let idx = channels.firstIndex(where: { $0.id == ch.id }) {
            channels[idx] = ch
        }
        engine.updateChannel(ch)
        channelErrors = engine.channelErrors
        saveConfiguration()
        server.broadcastState()
    }

    public func mastersDidMutate() {
        engine.updateMasters(
            monVol: monitorMasterVolume, strVol: streamMasterVolume, mfxVol: micFXMasterVolume,
            monMute: monitorMasterMuted, strMute: streamMasterMuted, mfxMute: micFXMasterMuted
        )
        saveConfiguration()
        server.broadcastState()
    }

    public func setMonitorOutput(_ uid: String) {
        monitorOutputUID = uid
        let bf = bufferFrames
        let eng = engine
        engineQueue.async {
            eng.startOutputs(monitorUID: uid, bufferFrames: bf, forceRestart: true)
        }
        saveConfiguration()
        server.broadcastState()
    }

    public func setBufferFrames(_ frames: UInt32) {
        bufferFrames = frames
        startEngine(forceRestart: true)
        saveConfiguration()
        server.broadcastState()
    }

    public func applyPreset(_ preset: VoicePreset, toChannelID id: String) {
        guard let idx = channels.firstIndex(where: { $0.id == id }) else { return }
        channels[idx].dsp = preset.dsp
        channels[idx].voiceIsolationEnabled = preset.voiceIsolation
        channels[idx].voiceIsolationStrength = preset.voiceIsolationStrength
        activePresetName = preset.name
        channelDidMutate(channels[idx])
    }

    public func addAppTapChannel(bundleID: String, appName: String) {
        if let existing = channels.first(where: {
            if case .appTap(let bid, _) = $0.kind { return bid == bundleID }
            return false
        }) {
            selectedChannelID = existing.id
            return
        }
        let palette = ["#34D399", "#FBBF24", "#A78BFA", "#F87171", "#38BDF8"]
        let color = palette[channels.count % palette.count]
        var ch = ChannelModel(
            id: "app-\(UUID().uuidString.prefix(8))",
            name: appName,
            kind: .appTap(bundleID: bundleID, appName: appName),
            sfSymbol: "app.badge.fill",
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

    public func openPluginUI(channelID: String, slotID: String) {
        engine.openPluginUI(channelID: channelID, slotID: slotID)
    }

    // MARK: - Voice Lab
    public func toggleVoiceLabRecord() {
        if engine.voiceLab.isRecording {
            voiceLabReport = engine.voiceLab.stopRecording()
            isVoiceLabRecording = false
        } else {
            voiceLabReport = nil
            engine.voiceLab.startRecording()
            isVoiceLabRecording = true
        }
    }

    public func toggleVoiceLabPlayback(processed: Bool) {
        if engine.voiceLab.isPlaying && engine.voiceLab.isPlayingProcessed == processed {
            engine.voiceLab.stopPlayback()
            voiceLabPlaying = false
        } else {
            voiceLabPlayProcessed = processed
            engine.voiceLab.startPlayback(processed: processed)
            voiceLabPlaying = true
        }
    }

    // MARK: - 24fps Isolated Lock-Free Meter Polling (pauses when window is hidden!)
    private func startMeterLoop() {
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                let hasVisibleWindow = NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized && $0.frame.width > 200 }
                if hasVisibleWindow {
                    let snap = self.engine.readAllMeters()
                    self.meters.channelMeters = snap.channels
                    self.meters.busMeters = snap.buses
                    self.meters.cpuLoadPercent = self.engine.cpuLoadPercent
                    self.meters.xrunCount = self.engine.xrunCount
                }
                if self.wsClientsCount != self.server.connectedClients {
                    self.wsClientsCount = self.server.connectedClients
                }

                if self.isVoiceLabRecording {
                    self.voiceLabProgress = self.engine.voiceLab.recordProgress
                    if !self.engine.voiceLab.isRecording {
                        self.voiceLabReport = self.engine.voiceLab.stopRecording()
                        self.isVoiceLabRecording = false
                    }
                }
                if self.voiceLabPlaying && !self.engine.voiceLab.isPlaying {
                    self.voiceLabPlaying = false
                }
            }
        }
    }

    // MARK: - Persistence
    public func saveConfiguration() {
        let cfg = AppConfiguration(
            channels: channels,
            monitorOutputUID: monitorOutputUID,
            bufferFrames: bufferFrames,
            monitorMasterVolume: monitorMasterVolume,
            streamMasterVolume: streamMasterVolume,
            micFXMasterVolume: micFXMasterVolume,
            monitorMasterMuted: monitorMasterMuted,
            streamMasterMuted: streamMasterMuted,
            micFXMasterMuted: micFXMasterMuted,
            apiPort: apiPort,
            activePresetName: activePresetName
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
        selectedChannelID = cfg.channels[0].id
        monitorOutputUID = cfg.monitorOutputUID
        bufferFrames = cfg.bufferFrames
        monitorMasterVolume = cfg.monitorMasterVolume
        streamMasterVolume = cfg.streamMasterVolume
        micFXMasterVolume = cfg.micFXMasterVolume
        monitorMasterMuted = cfg.monitorMasterMuted
        streamMasterMuted = cfg.streamMasterMuted
        micFXMasterMuted = cfg.micFXMasterMuted
        apiPort = cfg.apiPort
        activePresetName = cfg.activePresetName
        return true
    }

    // MARK: - Local Control API & Freedeck Bridge
    private func startControlServer() {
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
        server.start()
    }

    private func buildAPISnapshot() -> [String: Any] {
        let monName = outputDevices.first { $0.uid == monitorOutputUID }?.name ?? "Default"
        let liveMeters = engine.readAllMeters()
        let statuses = engine.channelRuntimeStatuses()
        return [
            "app": "VoxCore",
            "version": "1.0.0",
            "activePreset": activePresetName,
            "presets": SM7BPresets.all.map { $0.name },
            "driverLoaded": driverLoaded,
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
                    "monitorVolume": ch.monitorVolume,
                    "streamVolume": ch.streamVolume,
                    "micFXVolume": ch.micFXVolume,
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
                    "inputPeakDb": m.inputPeakL,
                    "outputPeakDb": m.outputPeakL,
                    "rmsDb": m.rmsL,
                    "lufs": m.lufs
                ]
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
            if let frames = payload["bufferFrames"] as? Int, [64, 128, 256, 512].contains(frames) {
                setBufferFrames(UInt32(frames))
                return ["ok": true, "state": buildAPISnapshot()]
            }
            return ["ok": false, "error": "Invalid bufferFrames (expected 64, 128, 256, or 512)"]

        default:
            return ["ok": false, "error": "Unknown action \(action)"]
        }
    }
}

private struct LiveCPUPill: View {
    @ObservedObject var meters: MeterBus

    var body: some View {
        Text(String(format: "DSP %.1f%%", meters.cpuLoadPercent))
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundColor(Theme.text1)
            .frame(width: 62, alignment: .center)
            .padding(.vertical, 2)
            .background(Theme.text1.opacity(0.13))
            .cornerRadius(4)
            .monospacedDigit()
    }
}

// MARK: - Main Window View
public struct MainConsoleView: View {
    @ObservedObject var state: AppState

    public var body: some View {
        VStack(spacing: 0) {
            // Top Studio Telemetry Bar
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Theme.cyan)
                    Text("VOXCORE")
                        .font(.system(size: 13, weight: .heavy, design: .monospaced))
                        .foregroundColor(Theme.text0)
                }

                Divider().frame(height: 16)

                telemetryPill("48 kHz", color: Theme.emerald)
                telemetryPill(String(format: "%.1f ms", state.latencyMs), color: Theme.cyan)
                LiveCPUPill(meters: state.meters)
                telemetryPill(state.driverLoaded ? "HAL LIVE" : "HAL INSTALL", color: state.driverLoaded ? Theme.emerald : Theme.amber)
                    .onTapGesture { state.showSettings = true }

                Spacer()

                Button(action: { state.showAddApp = true }) {
                    Label("Add App", systemImage: "plus.app")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(action: { state.showSettings = true }) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Theme.bg0)
            .overlay(Rectangle().frame(height: 1).foregroundColor(Theme.hairline), alignment: .bottom)

            // Main Split: Left Mixer Deck + Right Voice Studio Inspector
            HStack(spacing: 0) {
                // Left: Channel Strips + Master Output Buses
                VStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach($state.channels) { $ch in
                                ChannelStripView(
                                    channel: $ch,
                                    meters: state.meters,
                                    isSelected: state.selectedChannelID == ch.id,
                                    errorMessage: state.channelErrors[ch.id],
                                    onSelect: { state.selectedChannelID = ch.id },
                                    onChange: { state.channelDidMutate(ch) },
                                    onDelete: ch.kind.isHardware ? nil : { state.removeChannel(ch.id) }
                                )
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 12)
                    }

                    Spacer(minLength: 4)

                    // Master Bus Output Section
                    VStack(spacing: 6) {
                        HStack {
                            Text("OUTPUT BUSES")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundColor(Theme.text2)
                            Spacer()
                        }
                        MasterBusCard(
                            title: "Monitor Mix",
                            subtitle: state.outputDevices.first { $0.uid == state.monitorOutputUID }?.name ?? "Default",
                            accent: Theme.cyan,
                            active: state.engine.isMonitorRunning,
                            bus: .monitor,
                            volume: $state.monitorMasterVolume,
                            muted: $state.monitorMasterMuted,
                            meters: state.meters,
                            onChange: { state.mastersDidMutate() }
                        )
                        MasterBusCard(
                            title: "VoxCore MicFX",
                            subtitle: state.driverLoaded ? "Virtual Mic Device" : "Install HAL Driver",
                            accent: Theme.emerald,
                            active: state.driverLoaded,
                            bus: .micFX,
                            volume: $state.micFXMasterVolume,
                            muted: $state.micFXMasterMuted,
                            meters: state.meters,
                            onChange: { state.mastersDidMutate() }
                        )
                        MasterBusCard(
                            title: "VoxCore Stream",
                            subtitle: state.driverLoaded ? "Virtual Stream Submix" : "Install HAL Driver",
                            accent: Theme.violet,
                            active: state.driverLoaded,
                            bus: .stream,
                            volume: $state.streamMasterVolume,
                            muted: $state.streamMasterMuted,
                            meters: state.meters,
                            onChange: { state.mastersDidMutate() }
                        )
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
                .frame(width: 392)
                .background(Theme.bg0)
                .overlay(Rectangle().frame(width: 1).foregroundColor(Theme.hairline), alignment: .trailing)

                // Right: Voice Studio Inspector
                if let idx = state.channels.firstIndex(where: { $0.id == state.selectedChannelID }) {
                    VoiceStudioView(
                        state: state,
                        channel: $state.channels[idx],
                        onOpenPluginBrowser: { state.showPluginBrowser = true }
                    )
                } else {
                    Text("Select a channel")
                        .foregroundColor(Theme.text2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.bg1)
                }
            }
        }
        .preferredColorScheme(.dark)
        .frame(minWidth: 1080, minHeight: 720)
        .sheet(isPresented: $state.showPluginBrowser) {
            PluginBrowserSheet(state: state, targetChannelID: state.selectedChannelID)
        }
        .sheet(isPresented: $state.showAddApp) {
            AddAppTapSheet(state: state)
        }
        .sheet(isPresented: $state.showSettings) {
            SettingsSheet(state: state)
        }
    }

    private func telemetryPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundColor(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.13))
            .cornerRadius(4)
    }
}

@main
struct VoxCoreApplication: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("VoxCore") {
            MainConsoleView(state: state)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1160, height: 760)

        MenuBarExtra {
            if let mic = state.channels.first {
                Button(mic.mutedMicFX ? "Unmute SM7B MicFX" : "Mute SM7B MicFX") {
                    var updated = mic
                    updated.mutedMicFX.toggle()
                    state.channelDidMutate(updated)
                }
                Button(mic.voiceIsolationEnabled ? "Disable Voice Isolation (ANE)" : "Enable Voice Isolation (ANE)") {
                    var updated = mic
                    updated.voiceIsolationEnabled.toggle()
                    state.channelDidMutate(updated)
                }
                Divider()
                Menu("SM7B Preset (\(state.activePresetName))") {
                    ForEach(SM7BPresets.all) { p in
                        Button(p.name) { state.applyPreset(p, toChannelID: mic.id) }
                    }
                }
            }
            Divider()
            Button("Show VoxCore Console") {
                NSApp.activate(ignoringOtherApps: true)
                for w in NSApp.windows where w.title == "VoxCore" || w.isVisible {
                    w.makeKeyAndOrderFront(nil)
                }
            }
            Button("Quit VoxCore") {
                state.engine.stopAll()
                NSApp.terminate(nil)
            }
        } label: {
            let muted = state.channels.first?.mutedMicFX ?? false
            Image(systemName: muted ? "mic.slash.fill" : "waveform")
        }
    }
}
