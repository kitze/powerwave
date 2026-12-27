import Foundation
import CoreAudio
import CVoxDSP

public struct PluginRuntimeInfo: Equatable {
    public let slotID: String
    public let info: AvailablePlugin
    public let bypassed: Bool
    public let latencyMs: Double
    public let parameterCount: Int
    public let uiOpen: Bool
}

public struct PluginLatencyEntry: Equatable {
    public let slotID: String
    public let name: String
    public let format: String
    public let bypassed: Bool
    public let latencyMs: Double
    public let includedInMonitor: Bool
}

public struct ChannelLatencyBreakdown: Equatable {
    public let channelID: String
    public let monitorTapMode: MonitorTapMode
    public let sampleRate: Double
    public let bufferFrames: UInt32
    public let bufferRoundTripMs: Double
    public let dspLookaheadMs: Double
    public let pluginLatencies: [PluginLatencyEntry]
    public let monitorSkippedPlugins: [String]
    public let monitorTotalMs: Double
    public let micFXTotalMs: Double
    public let streamTotalMs: Double

    public var isVoiceIsolationSkippedOnMonitor: Bool {
        if let iso = pluginLatencies.first(where: { $0.slotID == "ane-iso" }) {
            return !iso.bypassed && !iso.includedInMonitor
        }
        return monitorSkippedPlugins.contains {
            $0.localizedCaseInsensitiveContains("ANE") || $0.localizedCaseInsensitiveContains("Isolation")
        }
    }

    public var voiceIsolationLatencyMs: Double? {
        pluginLatencies.first(where: { $0.slotID == "ane-iso" && !$0.bypassed })?.latencyMs
    }
}

/// Per-channel real-time audio runtime state (DSP + Voice Isolation + AU/VST3 Rack + 3 bus ring buffers)
final class ChannelRuntime {
    static let lowLatencyPluginThresholdMs: Double = 5.0

    let channelID: String
    var model: ChannelModel

    let dsp: OpaquePointer // VoxChannelDSP* (main MicFX/Stream path)
    let monitorDsp: OpaquePointer // VoxChannelDSP* (parallel zero-latency Monitor path when skipping ANE/high-latency plugins)
    let ringMonitor: OpaquePointer // VoxRingBuffer*
    let ringStream: OpaquePointer
    let ringMicFX: OpaquePointer

    // Hardware input OR Process Tap source
    var hwDeviceID: AudioDeviceID = kAudioObjectUnknown
    var hwIOProcID: AudioDeviceIOProcID?
    var processTap: ProcessTapCapture?
    var activeBufferFrames: UInt32 = 0
    var activeSampleRate: Double = 48000
    var ioCallbackCount: UInt64 = 0

    // Plugin chains (swapped atomically under an unfair/quick swap off audio thread)
    private let fxLock = NSLock()
    var voiceIsolationPlugin: HostedPluginInstance?
    var fxInstances: [HostedPluginInstance] = []

    // Real-time thread scratch buffers
    var bufL = [Float](repeating: 0, count: 4096)
    var bufR = [Float](repeating: 0, count: 4096)
    var rawL = [Float](repeating: 0, count: 4096)
    var rawR = [Float](repeating: 0, count: 4096)
    var monBufL = [Float](repeating: 0, count: 4096)
    var monBufR = [Float](repeating: 0, count: 4096)

    weak var voiceLab: VoiceLabRecorder?
    var isPrimaryMic: Bool = false

    init(model: ChannelModel, sampleRate: Double = 48000) {
        self.channelID = model.id
        self.model = model
        self.activeSampleRate = sampleRate
        self.dsp = vox_dsp_create(sampleRate)!
        self.monitorDsp = vox_dsp_create(sampleRate)!
        var cParams = model.dsp.toCParams()
        vox_dsp_set_params(dsp, &cParams)
        vox_dsp_set_params(monitorDsp, &cParams)
        self.ringMonitor = vox_ring_create(16384)!
        self.ringStream  = vox_ring_create(16384)!
        self.ringMicFX   = vox_ring_create(16384)!
    }

    deinit {
        stopSource()
        vox_dsp_destroy(dsp)
        vox_dsp_destroy(monitorDsp)
        vox_ring_destroy(ringMonitor)
        vox_ring_destroy(ringStream)
        vox_ring_destroy(ringMicFX)
    }

    func updateParams(_ newModel: ChannelModel) {
        self.model = newModel
        var cParams = newModel.dsp.toCParams()
        vox_dsp_set_params(dsp, &cParams)
        vox_dsp_set_params(monitorDsp, &cParams)
        fxLock.withLock {
            voiceIsolationPlugin?.bypassed = !newModel.voiceIsolationEnabled
            voiceIsolationPlugin?.setFirstParameterNormalized(newModel.voiceIsolationStrength)
            for slot in newModel.fxSlots {
                if let inst = fxInstances.first(where: { $0.slotID == slot.id }) {
                    inst.bypassed = newModel.rackBypassed || slot.bypassed
                }
            }
        }
    }

    func setVoiceIsolationPlugin(_ inst: HostedPluginInstance?) {
        fxLock.withLock {
            self.voiceIsolationPlugin = inst
            self.voiceIsolationPlugin?.bypassed = !model.voiceIsolationEnabled
            self.voiceIsolationPlugin?.setFirstParameterNormalized(model.voiceIsolationStrength)
        }
    }

    func setFXInstances(_ list: [HostedPluginInstance]) {
        fxLock.withLock {
            for inst in list {
                if let slot = model.fxSlots.first(where: { $0.id == inst.slotID }) {
                    inst.bypassed = model.rackBypassed || slot.bypassed
                }
            }
            self.fxInstances = list
        }
    }

    func reorderFXInstances(slotIDs: [String]) {
        fxLock.withLock {
            var byID = Dictionary(uniqueKeysWithValues: fxInstances.map { ($0.slotID, $0) })
            var ordered: [HostedPluginInstance] = []
            for id in slotIDs {
                if let inst = byID.removeValue(forKey: id) {
                    ordered.append(inst)
                }
            }
            for inst in fxInstances where byID[inst.slotID] != nil {
                ordered.append(inst)
            }
            fxInstances = ordered
        }
    }

    func fxInstance(forSlotID id: String) -> HostedPluginInstance? {
        fxLock.withLock {
            if id == "ane-iso" {
                return voiceIsolationPlugin
            }
            return fxInstances.first { $0.slotID == id }
        }
    }

    func stopSource(resetMeters: Bool = true) {
        if hwDeviceID != kAudioObjectUnknown, let proc = hwIOProcID {
            AudioDeviceStop(hwDeviceID, proc)
            AudioDeviceDestroyIOProcID(hwDeviceID, proc)
        }
        hwIOProcID = nil
        hwDeviceID = kAudioObjectUnknown
        activeBufferFrames = 0
        processTap?.stop()
        processTap = nil
        vox_ring_clear(ringMonitor)
        vox_ring_clear(ringStream)
        vox_ring_clear(ringMicFX)
        if resetMeters {
            vox_dsp_reset(dsp, activeSampleRate)
            vox_dsp_reset(monitorDsp, activeSampleRate)
        }
    }

    func isSourceHealthy(expectedBufferFrames: UInt32) -> Bool {
        guard activeBufferFrames == expectedBufferFrames else { return false }
        switch model.kind {
        case .hardwareInput(let uid, _):
            guard hwDeviceID != kAudioObjectUnknown, hwIOProcID != nil else { return false }
            guard CoreAudioDevices.isDeviceAlive(hwDeviceID) else { return false }
            guard CoreAudioDevices.isDeviceRunning(hwDeviceID) else { return false }
            guard let dev = CoreAudioDevices.device(forUID: uid), dev.objectID == hwDeviceID else { return false }
            return true
        case .appTap:
            return processTap?.isRunning == true
        }
    }

    func startSource(bufferFrames: UInt32, targetSampleRate: Double = 48000) -> String? {
        stopSource(resetMeters: true)
        maxRingFrames = max(256, bufferFrames * 3)
        switch model.kind {
        case .hardwareInput(let uid, _):
            guard let dev = CoreAudioDevices.device(forUID: uid) else {
                NSLog("[VoxCore] Input device not connected for %@ (uid=%@)", model.name, uid)
                return "Input device not connected"
            }
            hwDeviceID = dev.objectID
            let srErr = CoreAudioDevices.setNominalSampleRate(dev.objectID, rate: targetSampleRate)
            let effectiveSR: Double
            if srErr != noErr, let curSR = CoreAudioDevices.currentSampleRate(dev.objectID), curSR > 8000 {
                effectiveSR = curSR
            } else {
                effectiveSR = targetSampleRate
            }
            if abs(effectiveSR - activeSampleRate) > 1.0 {
                activeSampleRate = effectiveSR
                vox_dsp_reset(dsp, effectiveSR)
                vox_dsp_reset(monitorDsp, effectiveSR)
            }
            let appliedFrames = CoreAudioDevices.setBufferFrameSize(dev.objectID, frames: bufferFrames)
            maxRingFrames = max(256, max(bufferFrames, appliedFrames) * 3)

            let ptr = Unmanaged.passUnretained(self).toOpaque()
            var procID: AudioDeviceIOProcID?
            let err = AudioDeviceCreateIOProcID(dev.objectID, { _, _, inInputData, _, _, _, clientData in
                guard let clientData = clientData else { return noErr }
                let rt = Unmanaged<ChannelRuntime>.fromOpaque(clientData).takeUnretainedValue()
                rt.handleHardwareInput(inInputData)
                return noErr
            }, ptr, &procID)
            guard err == noErr, let validProc = procID else {
                hwDeviceID = kAudioObjectUnknown
                NSLog("[VoxCore] AudioDeviceCreateIOProcID failed for %@ (id=%u, OSStatus=%d)", dev.name, dev.objectID, err)
                return "Failed to attach CoreAudio input (OSStatus \(err))"
            }
            hwIOProcID = validProc
            let sErr = AudioDeviceStart(dev.objectID, validProc)
            if sErr != noErr {
                NSLog("[VoxCore] AudioDeviceStart failed for %@ (id=%u, OSStatus=%d)", dev.name, dev.objectID, sErr)
                stopSource(resetMeters: true)
                return "AudioDeviceStart input failed (OSStatus \(sErr))"
            }
            activeBufferFrames = bufferFrames
            NSLog("[VoxCore] Started hardware input %@ (id=%u, reqBuf=%u, actualBuf=%u, sr=%.0f)", dev.name, dev.objectID, bufferFrames, appliedFrames, effectiveSR)
            return nil

        case .appTap(let apps):
            let appName = model.name.isEmpty ? (apps.first?.appName ?? "Apps") : model.name
            let tap = ProcessTapCapture(bundleIDs: apps.map(\.bundleID), appName: appName) { [weak self] left, right, frames in
                self?.processAndDistribute(left: left, right: right, frames: frames)
            }
            if tap.start(bufferFrames: bufferFrames) {
                self.processTap = tap
                self.activeBufferFrames = bufferFrames
                return nil
            } else {
                let err = tap.lastError ?? "Tap failed"
                NSLog("[VoxCore] Process tap failed for %@: %@", appName, err)
                return err
            }
        }
    }

    private func handleHardwareInput(_ inData: UnsafePointer<AudioBufferList>?) {
        guard let inData = inData else { return }
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
        guard !abl.isEmpty, let firstData = abl[0].mData else { return }

        let mode: HardwareInputMode
        if case .hardwareInput(_, let m) = model.kind { mode = m } else { mode = .monoCh1 }

        // Handle both interleaved multi-channel (Scarlett 4i4 = 1 buffer x 6ch) and non-interleaved buffers
        let frames: Int
        if abl.count == 1 {
            let totalCh = max(1, Int(abl[0].mNumberChannels))
            frames = min(Int(abl[0].mDataByteSize) / (MemoryLayout<Float>.size * totalCh), bufL.count)
            let src = firstData.assumingMemoryBound(to: Float.self)
            bufL.withUnsafeMutableBufferPointer { dstL in
                bufR.withUnsafeMutableBufferPointer { dstR in
                    switch mode {
                    case .monoCh1:
                        let c = min(0, totalCh - 1)
                        for i in 0..<frames { let s = src[i * totalCh + c]; dstL[i] = s; dstR[i] = s }
                    case .monoCh2:
                        let c = min(1, totalCh - 1)
                        for i in 0..<frames { let s = src[i * totalCh + c]; dstL[i] = s; dstR[i] = s }
                    case .monoCh3:
                        let c = min(2, totalCh - 1)
                        for i in 0..<frames { let s = src[i * totalCh + c]; dstL[i] = s; dstR[i] = s }
                    case .monoCh4:
                        let c = min(3, totalCh - 1)
                        for i in 0..<frames { let s = src[i * totalCh + c]; dstL[i] = s; dstR[i] = s }
                    case .stereo12:
                        let c1 = min(1, totalCh - 1)
                        for i in 0..<frames { dstL[i] = src[i * totalCh]; dstR[i] = src[i * totalCh + c1] }
                    case .stereo34:
                        let c2 = min(2, totalCh - 1)
                        let c3 = min(3, totalCh - 1)
                        for i in 0..<frames { dstL[i] = src[i * totalCh + c2]; dstR[i] = src[i * totalCh + c3] }
                    }
                    processAndDistribute(left: dstL.baseAddress!, right: dstR.baseAddress!, frames: UInt32(frames))
                }
            }
        } else {
            let totalCh = abl.count
            frames = min(Int(abl[0].mDataByteSize) / MemoryLayout<Float>.size, bufL.count)
            func ptr(_ idx: Int) -> UnsafeMutablePointer<Float> {
                let c = min(idx, totalCh - 1)
                return abl[c].mData!.assumingMemoryBound(to: Float.self)
            }
            bufL.withUnsafeMutableBufferPointer { dstL in
                bufR.withUnsafeMutableBufferPointer { dstR in
                    switch mode {
                    case .monoCh1:
                        let p = ptr(0); memcpy(dstL.baseAddress!, p, frames * 4); memcpy(dstR.baseAddress!, p, frames * 4)
                    case .monoCh2:
                        let p = ptr(1); memcpy(dstL.baseAddress!, p, frames * 4); memcpy(dstR.baseAddress!, p, frames * 4)
                    case .monoCh3:
                        let p = ptr(2); memcpy(dstL.baseAddress!, p, frames * 4); memcpy(dstR.baseAddress!, p, frames * 4)
                    case .monoCh4:
                        let p = ptr(3); memcpy(dstL.baseAddress!, p, frames * 4); memcpy(dstR.baseAddress!, p, frames * 4)
                    case .stereo12:
                        memcpy(dstL.baseAddress!, ptr(0), frames * 4); memcpy(dstR.baseAddress!, ptr(1), frames * 4)
                    case .stereo34:
                        memcpy(dstL.baseAddress!, ptr(2), frames * 4); memcpy(dstR.baseAddress!, ptr(3), frames * 4)
                    }
                    processAndDistribute(left: dstL.baseAddress!, right: dstR.baseAddress!, frames: UInt32(frames))
                }
            }
        }
    }

    var maxRingFrames: UInt32 = 384

    func processAndDistribute(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: UInt32) {
        let n = Int(frames)
        guard n > 0, n <= rawL.count else { return }
        ioCallbackCount &+= 1

        let byteCount = n * MemoryLayout<Float>.size
        let tapMode = model.monitorTapMode
        let needRawCopy = (tapMode != .full) || (isPrimaryMic && voiceLab?.isRecording == true)
        if needRawCopy {
            rawL.withUnsafeMutableBufferPointer { rLPtr in
                rawR.withUnsafeMutableBufferPointer { rRPtr in
                    memcpy(rLPtr.baseAddress!, left, byteCount)
                    memcpy(rRPtr.baseAddress!, right, byteCount)
                }
            }
        }

        var monCaptured = false
        if tapMode == .raw {
            rawL.withUnsafeBufferPointer { rLPtr in
                rawR.withUnsafeBufferPointer { rRPtr in
                    _ = vox_ring_write(ringMonitor, rLPtr.baseAddress!, rRPtr.baseAddress!, frames)
                }
            }
            monCaptured = true
        }

        // 1. Optional Apple Neural Engine AUSoundIsolation (runs pre-EQ/Comp to strip room noise first!)
        var isoActive = false
        var isoLatencyMs: Double = 0
        if fxLock.try() {
            if let iso = voiceIsolationPlugin, !iso.bypassed {
                isoActive = true
                isoLatencyMs = iso.latencyMs
                iso.processStereo(left: left, right: right, frames: frames)
            }
            fxLock.unlock()
        }

        // 2. Lock-free C11 Studio DSP (HPF 24dB/oct, Gate, 4-band EQ, De-Esser, Comp, ClipGuard Limiter, FFT, LUFS)
        vox_dsp_process_stereo(dsp, left, right, frames)

        // Tap Monitor bus after C11 DSP when skipping plugins or skipping high-latency Voice Isolation
        if !monCaptured {
            let skipIsoForMonitor = (tapMode == .dspOnly)
                || (tapMode == .lowLatencyPlugins && isoActive && isoLatencyMs > Self.lowLatencyPluginThresholdMs)
            if skipIsoForMonitor {
                if isoActive {
                    // Run parallel zero-latency C11 DSP on dry audio so Monitor never gets the 76ms ANE delay
                    rawL.withUnsafeBufferPointer { rLPtr in
                        rawR.withUnsafeBufferPointer { rRPtr in
                            monBufL.withUnsafeMutableBufferPointer { mLPtr in
                                monBufR.withUnsafeMutableBufferPointer { mRPtr in
                                    memcpy(mLPtr.baseAddress!, rLPtr.baseAddress!, byteCount)
                                    memcpy(mRPtr.baseAddress!, rRPtr.baseAddress!, byteCount)
                                    vox_dsp_process_stereo(monitorDsp, mLPtr.baseAddress!, mRPtr.baseAddress!, frames)
                                    _ = vox_ring_write(ringMonitor, mLPtr.baseAddress!, mRPtr.baseAddress!, frames)
                                }
                            }
                        }
                    }
                } else {
                    _ = vox_ring_write(ringMonitor, left, right, frames)
                }
                monCaptured = true
            }
        }

        // 3. Ordered AU / VST3 Plugin Rack (Elgato Marketplace AUs, standalone Voice Focus AU, FabFilter, etc.)
        if fxLock.try() {
            for plugin in fxInstances where !plugin.bypassed {
                if tapMode == .lowLatencyPlugins && !monCaptured && plugin.latencyMs > Self.lowLatencyPluginThresholdMs {
                    _ = vox_ring_write(ringMonitor, left, right, frames)
                    monCaptured = true
                }
                plugin.processStereo(left: left, right: right, frames: frames)
            }
            fxLock.unlock()
        }

        if isPrimaryMic, let lab = voiceLab, lab.isRecording {
            rawL.withUnsafeBufferPointer { rLPtr in
                rawR.withUnsafeBufferPointer { rRPtr in
                    lab.ingestAudio(
                        rawL: rLPtr.baseAddress!,
                        rawR: rRPtr.baseAddress!,
                        procL: left,
                        procR: right,
                        frames: n,
                        sampleRate: activeSampleRate
                    )
                }
            }
        }

        // 4. Fan out to all 3 lock-free mix bus ring buffers (adaptive consumers handle clock drift smoothly — never hard-clear!)
        if !monCaptured {
            _ = vox_ring_write(ringMonitor, left, right, frames)
        }
        _ = vox_ring_write(ringStream,  left, right, frames)
        _ = vox_ring_write(ringMicFX,   left, right, frames)
    }

    func capturePluginStates() -> [String: String] {
        var states: [String: String] = [:]
        let instances = fxLock.withLock { fxInstances }
        for inst in instances {
            if let b64 = inst.captureStateBase64() {
                states[inst.slotID] = b64
            }
        }
        return states
    }

    func capturePluginChainSnapshots() -> [VoiceLabPluginSnapshot] {
        let (iso, slots) = fxLock.withLock { (voiceIsolationPlugin, fxInstances) }
        var list: [VoiceLabPluginSnapshot] = []
        if let iso = iso {
            list.append(VoiceLabPluginSnapshot(
                slotId: iso.slotID,
                format: iso.info.format.rawValue,
                name: iso.info.name,
                vendor: iso.info.vendor,
                componentId: iso.info.componentIdentifierString,
                bypassed: iso.bypassed,
                parameters: iso.captureReadableParameters(),
                stateBase64: iso.captureStateBase64()
            ))
        }
        for inst in slots {
            list.append(VoiceLabPluginSnapshot(
                slotId: inst.slotID,
                format: inst.info.format.rawValue,
                name: inst.info.name,
                vendor: inst.info.vendor,
                componentId: inst.info.componentIdentifierString,
                bypassed: inst.bypassed,
                parameters: inst.captureReadableParameters(),
                stateBase64: inst.captureStateBase64()
            ))
        }
        return list
    }

    func readMeters() -> MeterData {
        var snap = VoxMeterSnapshot()
        vox_dsp_read_meters(dsp, &snap)
        return MeterData.fromC(snap)
    }
}

/// Master low-latency CoreAudio mixing & routing engine
public final class VoxAudioEngine {
    public let voiceLab = VoiceLabRecorder()
    public private(set) var bufferFrames: UInt32 = 64
    public private(set) var sampleRate: Double = 48000
    public private(set) var isMonitorRunning: Bool = false
    public private(set) var isMicFXDriverConnected: Bool = false
    public private(set) var isStreamDriverConnected: Bool = false
    public private(set) var cpuLoadPercent: Double = 0.0
    public private(set) var xrunCount: Int = 0
    public private(set) var channelErrors: [String: String] = [:]

    /// Invoked on a background queue when coreaudiod restarts (serviceRestarted = true)
    /// or the CoreAudio hardware device list changes (serviceRestarted = false).
    public var onHardwareTopologyChanged: ((Bool) -> Void)?

    /// Invoked when a hosted plugin UI closes so callers can snapshot & persist plugin state.
    public var onPluginStateChanged: (() -> Void)?

    private let stateLock = NSLock()
    private var runtimes: [ChannelRuntime] = []
    private let caEventQueue = DispatchQueue(label: "com.kitze.voxcore.coreaudio.events")
    private var devicesListenerBlock: AudioObjectPropertyListenerBlock?
    private var restartListenerBlock: AudioObjectPropertyListenerBlock?
    private var lastDeviceSignature: [String] = []
    private var outputBufferFrames: UInt32 = 0
    private var activeMonitorUID: String = ""

    // Master bus volumes / mutes
    private var masterVolMonitor: Float = 1.0
    private var masterVolStream: Float = 1.0
    private var masterVolMicFX: Float = 1.0
    private var masterMuteMonitor: Bool = false
    private var masterMuteStream: Bool = false
    private var masterMuteMicFX: Bool = false

    // Bus master DSP meters
    private let busMeterMonitor: OpaquePointer
    private let busMeterStream: OpaquePointer
    private let busMeterMicFX: OpaquePointer

    // CoreAudio output devices
    private var monitorDevID: AudioDeviceID = kAudioObjectUnknown
    private var monitorProcID: AudioDeviceIOProcID?

    private var micFXDevID: AudioDeviceID = kAudioObjectUnknown
    private var micFXProcID: AudioDeviceIOProcID?

    private var streamDevID: AudioDeviceID = kAudioObjectUnknown
    private var streamProcID: AudioDeviceIOProcID?

    // Dedicated mix scratch buffers per output thread (zero cross-thread contention!)
    private var monL = [Float](repeating: 0, count: 4096), monR = [Float](repeating: 0, count: 4096)
    private var strL = [Float](repeating: 0, count: 4096), strR = [Float](repeating: 0, count: 4096)
    private var mfxL = [Float](repeating: 0, count: 4096), mfxR = [Float](repeating: 0, count: 4096)

    public init() {
        var flat = vox_dsp_default_params()
        flat.bypass_all = true
        self.busMeterMonitor = vox_dsp_create(48000)!
        self.busMeterStream  = vox_dsp_create(48000)!
        self.busMeterMicFX   = vox_dsp_create(48000)!
        vox_dsp_set_params(busMeterMonitor, &flat)
        vox_dsp_set_params(busMeterStream,  &flat)
        vox_dsp_set_params(busMeterMicFX,   &flat)
        self.lastDeviceSignature = CoreAudioDevices.deviceTopologySignature()
        installCoreAudioListeners()
    }

    deinit {
        removeCoreAudioListeners()
        stopAll()
        vox_dsp_destroy(busMeterMonitor)
        vox_dsp_destroy(busMeterStream)
        vox_dsp_destroy(busMeterMicFX)
    }

    private func installCoreAudioListeners() {
        let sysObj = AudioObjectID(kAudioObjectSystemObject)

        var restartAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyServiceRestarted,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let restartBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self = self else { return }
            NSLog("[VoxCore] CoreAudio daemon (coreaudiod) restarted — triggering full reconnect")
            self.lastDeviceSignature = []
            self.onHardwareTopologyChanged?(true)
        }
        if AudioObjectAddPropertyListenerBlock(sysObj, &restartAddr, caEventQueue, restartBlock) == noErr {
            self.restartListenerBlock = restartBlock
        }

        var devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devicesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self = self else { return }
            let sig = CoreAudioDevices.deviceTopologySignature()
            guard sig != self.lastDeviceSignature else { return }
            self.lastDeviceSignature = sig
            NSLog("[VoxCore] CoreAudio hardware device list changed (%d devices) — triggering device sync", sig.count)
            self.onHardwareTopologyChanged?(false)
        }
        if AudioObjectAddPropertyListenerBlock(sysObj, &devicesAddr, caEventQueue, devicesBlock) == noErr {
            self.devicesListenerBlock = devicesBlock
        }
    }

    private func removeCoreAudioListeners() {
        let sysObj = AudioObjectID(kAudioObjectSystemObject)
        if let block = restartListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyServiceRestarted,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(sysObj, &addr, caEventQueue, block)
            restartListenerBlock = nil
        }
        if let block = devicesListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(sysObj, &addr, caEventQueue, block)
            devicesListenerBlock = nil
        }
    }

    public func setSampleRate(_ rate: Double) {
        let allowed: [Double] = [44100, 48000, 96000]
        guard allowed.contains(rate) else { return }
        self.sampleRate = rate
        vox_dsp_reset(busMeterMonitor, rate)
        vox_dsp_reset(busMeterStream, rate)
        vox_dsp_reset(busMeterMicFX, rate)
    }

    public func syncChannels(_ models: [ChannelModel], bufferFrames: UInt32, forceRestart: Bool = false) {
        let bufferChanged = (self.bufferFrames != bufferFrames)
        self.bufferFrames = bufferFrames

        // Snapshot existing runtimes in nanoseconds — NEVER hold stateLock across CoreAudio IPC!
        let existingById: [String: ChannelRuntime] = stateLock.withLock {
            Dictionary(uniqueKeysWithValues: runtimes.map { ($0.channelID, $0) })
        }
        var next: [ChannelRuntime] = []
        var toStart: [(ChannelRuntime, String)] = []

        for (idx, m) in models.enumerated() {
            if let rt = existingById[m.id] {
                let kindChanged = (rt.model.kind != m.kind)
                let needsRestart = forceRestart
                    || kindChanged
                    || bufferChanged
                    || !rt.isSourceHealthy(expectedBufferFrames: bufferFrames)
                rt.isPrimaryMic = (idx == 0)
                rt.voiceLab = voiceLab
                rt.updateParams(m)
                if needsRestart {
                    toStart.append((rt, m.id))
                }
                next.append(rt)
            } else {
                let rt = ChannelRuntime(model: m, sampleRate: sampleRate)
                rt.isPrimaryMic = (idx == 0)
                rt.voiceLab = voiceLab
                toStart.append((rt, m.id))
                next.append(rt)

                // Async load Apple Neural Engine Voice Isolation AU + saved FX slots
                let slotModels = m.fxSlots
                let wantIso = m.voiceIsolationEnabled
                let isoPlugin = PluginScanner.appleSoundIsolationPlugin()
                Task { [weak self] in
                    guard let self = self else { return }
                    if wantIso {
                        let iso = HostedPluginInstance(slotID: "ane-iso", info: isoPlugin, bypassed: false)
                        iso.onWindowClosed = { [weak self] in self?.onPluginStateChanged?() }
                        if await iso.load(sampleRate: self.sampleRate, maxFrames: max(1024, bufferFrames)) {
                            rt.setVoiceIsolationPlugin(iso)
                        }
                    }
                    var loaded: [HostedPluginInstance] = []
                    for s in slotModels {
                        let inst = HostedPluginInstance(slotID: s.id, info: s.plugin, bypassed: m.rackBypassed || s.bypassed)
                        inst.onWindowClosed = { [weak self] in self?.onPluginStateChanged?() }
                        if await inst.load(sampleRate: self.sampleRate, maxFrames: max(1024, bufferFrames), stateBase64: s.stateBase64) {
                            loaded.append(inst)
                        }
                    }
                    rt.setFXInstances(loaded)
                }
            }
        }

        // Publish updated runtime list immediately so audio threads & UI never stall
        let nextIds = Set(next.map { $0.channelID })
        let removed = existingById.filter { !nextIds.contains($0.key) }.map { $0.value }
        stateLock.withLock {
            runtimes = next
        }

        // Run slow CoreAudio start/stop IPC completely lock-free!
        for rt in removed {
            rt.stopSource()
        }
        var errors: [String: String] = [:]
        for (rt, chId) in toStart {
            if let err = rt.startSource(bufferFrames: bufferFrames, targetSampleRate: sampleRate) {
                errors[chId] = err
            }
        }

        stateLock.withLock {
            channelErrors = errors
        }
    }

    public func updateChannel(_ model: ChannelModel) {
        stateLock.lock()
        let rt = runtimes.first { $0.channelID == model.id }
        stateLock.unlock()
        guard let rt = rt else { return }

        let kindChanged = rt.model.kind != model.kind
        let isoNeedsLoad = model.voiceIsolationEnabled && (rt.voiceIsolationPlugin == nil)
        rt.updateParams(model)

        if kindChanged {
            let err = rt.startSource(bufferFrames: bufferFrames, targetSampleRate: sampleRate)
            stateLock.withLock { channelErrors[model.id] = err }
        }
        if isoNeedsLoad {
            let isoPlugin = PluginScanner.appleSoundIsolationPlugin()
            let strength = model.voiceIsolationStrength
            Task { [weak self] in
                guard let self = self else { return }
                let iso = HostedPluginInstance(slotID: "ane-iso", info: isoPlugin, bypassed: false)
                iso.onWindowClosed = { [weak self] in self?.onPluginStateChanged?() }
                if await iso.load(sampleRate: self.sampleRate, maxFrames: max(1024, self.bufferFrames)) {
                    iso.setFirstParameterNormalized(strength)
                    rt.setVoiceIsolationPlugin(iso)
                }
            }
        }
    }

    public func addPlugin(_ plugin: AvailablePlugin, toChannel channelID: String, slotID: String) async -> Bool {
        let rt = stateLock.withLock { runtimes.first { $0.channelID == channelID } }
        guard let rt = rt else { return false }

        let inst = HostedPluginInstance(slotID: slotID, info: plugin, bypassed: rt.model.rackBypassed)
        inst.onWindowClosed = { [weak self] in self?.onPluginStateChanged?() }
        guard await inst.load(sampleRate: sampleRate, maxFrames: max(1024, bufferFrames)) else { return false }
        var cur = rt.fxInstances
        cur.append(inst)
        rt.setFXInstances(cur)
        return true
    }

    public func removePlugin(slotID: String, fromChannel channelID: String) {
        stateLock.lock()
        let rt = runtimes.first { $0.channelID == channelID }
        stateLock.unlock()
        guard let rt = rt else { return }
        if let inst = rt.fxInstance(forSlotID: slotID) {
            inst.closeUI()
            inst.unload()
        }
        rt.setFXInstances(rt.fxInstances.filter { $0.slotID != slotID })
    }

    public func reorderPlugins(channelID: String, orderedSlotIDs: [String]) {
        guard let rt = stateLock.withLock({ runtimes.first { $0.channelID == channelID } }) else { return }
        rt.reorderFXInstances(slotIDs: orderedSlotIDs)
    }

    public func pluginInstance(channelID: String, slotID: String) -> HostedPluginInstance? {
        guard let rt = stateLock.withLock({ runtimes.first { $0.channelID == channelID } }) else { return nil }
        return rt.fxInstance(forSlotID: slotID)
    }

    @MainActor
    public func pluginRuntimeInfos(forChannel channelID: String) -> [PluginRuntimeInfo] {
        guard let rt = stateLock.withLock({ runtimes.first { $0.channelID == channelID } }) else { return [] }
        var out: [PluginRuntimeInfo] = []
        if let iso = rt.voiceIsolationPlugin {
            out.append(PluginRuntimeInfo(
                slotID: iso.slotID,
                info: iso.info,
                bypassed: iso.bypassed,
                latencyMs: iso.latencyMs,
                parameterCount: iso.detailedParameters().count,
                uiOpen: iso.isUIOpen
            ))
        }
        for inst in rt.fxInstances {
            out.append(PluginRuntimeInfo(
                slotID: inst.slotID,
                info: inst.info,
                bypassed: inst.bypassed,
                latencyMs: inst.latencyMs,
                parameterCount: inst.detailedParameters().count,
                uiOpen: inst.isUIOpen
            ))
        }
        return out
    }

    public func latencyBreakdown(forChannel channelID: String, channelModel: ChannelModel? = nil, bufferFramesOverride: UInt32? = nil) -> ChannelLatencyBreakdown {
        let rt = stateLock.withLock { runtimes.first { $0.channelID == channelID } }
        let model = channelModel ?? rt?.model
        let mode = model?.monitorTapMode ?? .dspOnly
        let sr = rt?.activeSampleRate ?? sampleRate
        let rtBF = rt?.activeBufferFrames ?? 0
        let bf = rtBF > 0 ? rtBF : (bufferFramesOverride ?? bufferFrames)
        let roundTripMs = (Double(bf) / max(8000.0, sr)) * 1000.0 * 2.0
        let dspEnabled = !(model?.dsp.bypassAll ?? true)
        let limEnabled = (model?.dsp.limiterEnabled ?? false) && dspEnabled
        let dspLookaheadMs = limEnabled ? 1.0 : 0.0

        var entries: [PluginLatencyEntry] = []
        var skipped: [String] = []
        var fullPluginMs: Double = 0
        var monPluginMs: Double = 0
        var monStoppedAtHighLat = false

        func record(_ inst: HostedPluginInstance, isIso: Bool) {
            let active = !inst.bypassed
            let latMs = active ? inst.latencyMs : 0.0
            let includedInMon: Bool
            if !active {
                includedInMon = false
            } else {
                fullPluginMs += latMs
                switch mode {
                case .raw, .dspOnly:
                    includedInMon = false
                    skipped.append(isIso ? "ANE \(Int(latMs.rounded()))ms" : "\(inst.info.name) \(Int(latMs.rounded()))ms")
                case .lowLatencyPlugins:
                    if !monStoppedAtHighLat && latMs <= ChannelRuntime.lowLatencyPluginThresholdMs {
                        includedInMon = true
                        monPluginMs += latMs
                    } else {
                        monStoppedAtHighLat = true
                        includedInMon = false
                        skipped.append(isIso ? "ANE \(Int(latMs.rounded()))ms" : "\(inst.info.name) \(Int(latMs.rounded()))ms")
                    }
                case .full:
                    includedInMon = true
                    monPluginMs += latMs
                }
            }
            entries.append(PluginLatencyEntry(
                slotID: inst.slotID,
                name: inst.info.name,
                format: inst.info.format.rawValue,
                bypassed: inst.bypassed,
                latencyMs: inst.latencyMs,
                includedInMonitor: includedInMon
            ))
        }

        if let iso = rt?.voiceIsolationPlugin {
            record(iso, isIso: true)
        } else if let m = model, m.voiceIsolationEnabled {
            // Estimated Apple AUSoundIsolation latency before async instantiation completes
            let estMs = 76.35
            fullPluginMs += estMs
            let included = (mode == .full)
            if !included { skipped.append("ANE 76ms") } else { monPluginMs += estMs }
            entries.append(PluginLatencyEntry(slotID: "ane-iso", name: "AUSoundIsolation (Neural Engine)", format: "AU", bypassed: false, latencyMs: estMs, includedInMonitor: included))
        }

        if let slots = rt?.fxInstances {
            for inst in slots { record(inst, isIso: false) }
        }

        let monTotal = roundTripMs + (mode == .raw ? 0.0 : dspLookaheadMs) + monPluginMs
        let fullTotal = roundTripMs + dspLookaheadMs + fullPluginMs
        return ChannelLatencyBreakdown(
            channelID: channelID,
            monitorTapMode: mode,
            sampleRate: sr,
            bufferFrames: bf,
            bufferRoundTripMs: roundTripMs,
            dspLookaheadMs: dspLookaheadMs,
            pluginLatencies: entries,
            monitorSkippedPlugins: skipped,
            monitorTotalMs: monTotal,
            micFXTotalMs: fullTotal,
            streamTotalMs: fullTotal
        )
    }

    @MainActor
    public func openPluginUI(channelID: String, slotID: String) {
        stateLock.lock()
        let rt = runtimes.first { $0.channelID == channelID }
        stateLock.unlock()
        rt?.fxInstance(forSlotID: slotID)?.openUI()
    }

    public func updateMasters(monVol: Float, strVol: Float, mfxVol: Float, monMute: Bool, strMute: Bool, mfxMute: Bool) {
        stateLock.withLock {
            masterVolMonitor = monVol
            masterVolStream = strVol
            masterVolMicFX = mfxVol
            masterMuteMonitor = monMute
            masterMuteStream = strMute
            masterMuteMicFX = mfxMute
        }
    }

    private func areOutputsHealthy(monitorUID: String, bufferFrames: UInt32) -> Bool {
        guard outputBufferFrames == bufferFrames else { return false }

        // Check Monitor output
        let targetMon = CoreAudioDevices.device(forUID: monitorUID) ?? CoreAudioDevices.outputDevices().first
        if let mon = targetMon {
            guard isMonitorRunning,
                  monitorDevID == mon.objectID,
                  activeMonitorUID == mon.uid,
                  CoreAudioDevices.isDeviceAlive(monitorDevID),
                  CoreAudioDevices.isDeviceRunning(monitorDevID) else {
                return false
            }
        }

        // Check Virtual MicFX driver output
        if let mfx = CoreAudioDevices.device(forUID: CoreAudioDevices.micFXDeviceUID) {
            guard isMicFXDriverConnected,
                  micFXDevID == mfx.objectID,
                  CoreAudioDevices.isDeviceAlive(micFXDevID),
                  CoreAudioDevices.isDeviceRunning(micFXDevID) else {
                return false
            }
        } else if isMicFXDriverConnected {
            return false
        }

        // Check Virtual Stream driver output
        if let str = CoreAudioDevices.device(forUID: CoreAudioDevices.streamDeviceUID) {
            guard isStreamDriverConnected,
                  streamDevID == str.objectID,
                  CoreAudioDevices.isDeviceAlive(streamDevID),
                  CoreAudioDevices.isDeviceRunning(streamDevID) else {
                return false
            }
        } else if isStreamDriverConnected {
            return false
        }

        return true
    }

    public func startOutputs(monitorUID: String, bufferFrames: UInt32, forceRestart: Bool = true) {
        if !forceRestart && areOutputsHealthy(monitorUID: monitorUID, bufferFrames: bufferFrames) {
            return
        }
        self.bufferFrames = bufferFrames
        self.outputBufferFrames = bufferFrames
        stopOutputs()

        // 1. Monitor Output (Headphones / Speakers)
        if let dev = CoreAudioDevices.device(forUID: monitorUID)
            ?? CoreAudioDevices.outputDevices().first {
            monitorDevID = dev.objectID
            activeMonitorUID = dev.uid
            CoreAudioDevices.setBufferFrameSize(dev.objectID, frames: bufferFrames)
            let ptr = Unmanaged.passUnretained(self).toOpaque()
            var proc: AudioDeviceIOProcID?
            let cErr = AudioDeviceCreateIOProcID(dev.objectID, { _, _, _, _, outOutputData, _, clientData in
                guard let clientData = clientData else { return noErr }
                Unmanaged<VoxAudioEngine>.fromOpaque(clientData).takeUnretainedValue()
                    .renderOutputBus(.monitor, outData: outOutputData)
                return noErr
            }, ptr, &proc)
            if cErr == noErr, let p = proc {
                monitorProcID = p
                let sErr = AudioDeviceStart(dev.objectID, p)
                isMonitorRunning = (sErr == noErr)
                if sErr != noErr {
                    NSLog("[VoxCore] AudioDeviceStart monitor failed for %@ (OSStatus=%d)", dev.name, sErr)
                }
            } else {
                NSLog("[VoxCore] AudioDeviceCreateIOProcID monitor failed for %@ (OSStatus=%d)", dev.name, cErr)
            }
        }

        // 2. Virtual VoxCore MicFX Driver Output (if VoxCoreAudio.driver is installed)
        if let mfx = CoreAudioDevices.device(forUID: CoreAudioDevices.micFXDeviceUID) {
            micFXDevID = mfx.objectID
            CoreAudioDevices.setNominalSampleRate(mfx.objectID, rate: 48000)
            CoreAudioDevices.setBufferFrameSize(mfx.objectID, frames: bufferFrames)
            let ptr = Unmanaged.passUnretained(self).toOpaque()
            var proc: AudioDeviceIOProcID?
            let cErr = AudioDeviceCreateIOProcID(mfx.objectID, { _, _, _, _, outOutputData, _, clientData in
                guard let clientData = clientData else { return noErr }
                Unmanaged<VoxAudioEngine>.fromOpaque(clientData).takeUnretainedValue()
                    .renderOutputBus(.micFX, outData: outOutputData)
                return noErr
            }, ptr, &proc)
            if cErr == noErr, let p = proc {
                micFXProcID = p
                let sErr = AudioDeviceStart(mfx.objectID, p)
                isMicFXDriverConnected = (sErr == noErr)
                if sErr != noErr {
                    NSLog("[VoxCore] AudioDeviceStart MicFX failed (OSStatus=%d)", sErr)
                }
            } else {
                NSLog("[VoxCore] AudioDeviceCreateIOProcID MicFX failed (OSStatus=%d)", cErr)
            }
        }

        // 3. Virtual VoxCore Stream Driver Output
        if let str = CoreAudioDevices.device(forUID: CoreAudioDevices.streamDeviceUID) {
            streamDevID = str.objectID
            CoreAudioDevices.setNominalSampleRate(str.objectID, rate: 48000)
            CoreAudioDevices.setBufferFrameSize(str.objectID, frames: bufferFrames)
            let ptr = Unmanaged.passUnretained(self).toOpaque()
            var proc: AudioDeviceIOProcID?
            let cErr = AudioDeviceCreateIOProcID(str.objectID, { _, _, _, _, outOutputData, _, clientData in
                guard let clientData = clientData else { return noErr }
                Unmanaged<VoxAudioEngine>.fromOpaque(clientData).takeUnretainedValue()
                    .renderOutputBus(.stream, outData: outOutputData)
                return noErr
            }, ptr, &proc)
            if cErr == noErr, let p = proc {
                streamProcID = p
                let sErr = AudioDeviceStart(str.objectID, p)
                isStreamDriverConnected = (sErr == noErr)
                if sErr != noErr {
                    NSLog("[VoxCore] AudioDeviceStart Stream failed (OSStatus=%d)", sErr)
                }
            } else {
                NSLog("[VoxCore] AudioDeviceCreateIOProcID Stream failed (OSStatus=%d)", cErr)
            }
        }
    }

    public func stopOutputs() {
        isMonitorRunning = false
        isMicFXDriverConnected = false
        isStreamDriverConnected = false
        activeMonitorUID = ""
        outputBufferFrames = 0
        if monitorDevID != kAudioObjectUnknown, let p = monitorProcID {
            AudioDeviceStop(monitorDevID, p); AudioDeviceDestroyIOProcID(monitorDevID, p)
        }
        monitorProcID = nil; monitorDevID = kAudioObjectUnknown

        if micFXDevID != kAudioObjectUnknown, let p = micFXProcID {
            AudioDeviceStop(micFXDevID, p); AudioDeviceDestroyIOProcID(micFXDevID, p)
        }
        micFXProcID = nil; micFXDevID = kAudioObjectUnknown

        if streamDevID != kAudioObjectUnknown, let p = streamProcID {
            AudioDeviceStop(streamDevID, p); AudioDeviceDestroyIOProcID(streamDevID, p)
        }
        streamProcID = nil; streamDevID = kAudioObjectUnknown
    }

    public func stopAll() {
        stopOutputs()
        stateLock.withLock {
            for rt in runtimes { rt.stopSource() }
            runtimes.removeAll()
        }
    }

    private func renderOutputBus(_ bus: BusID, outData: UnsafeMutablePointer<AudioBufferList>?) {
        guard let outData = outData else { return }
        let abl = UnsafeMutableAudioBufferListPointer(outData)
        guard !abl.isEmpty, let firstPtr = abl[0].mData else { return }

        let t0 = CFAbsoluteTimeGetCurrent()
        let isInterleaved = (abl.count == 1)
        let outCh = isInterleaved ? max(1, Int(abl[0].mNumberChannels)) : abl.count
        let frames = min(
            isInterleaved ? Int(abl[0].mDataByteSize) / (4 * outCh) : Int(abl[0].mDataByteSize) / 4,
            4096
        )
        guard frames > 0 else { return }

        let mixL: UnsafeMutablePointer<Float>
        let mixR: UnsafeMutablePointer<Float>
        switch bus {
        case .monitor: mixL = monL.withUnsafeMutableBufferPointer { $0.baseAddress! }; mixR = monR.withUnsafeMutableBufferPointer { $0.baseAddress! }
        case .stream:  mixL = strL.withUnsafeMutableBufferPointer { $0.baseAddress! }; mixR = strR.withUnsafeMutableBufferPointer { $0.baseAddress! }
        case .micFX:   mixL = mfxL.withUnsafeMutableBufferPointer { $0.baseAddress! }; mixR = mfxR.withUnsafeMutableBufferPointer { $0.baseAddress! }
        }
        memset(mixL, 0, frames * 4)
        memset(mixR, 0, frames * 4)

        // Copy lightweight snapshot & master gains in nanoseconds so output threads NEVER drop blocks on lock contention!
        stateLock.lock()
        let activeRuntimes = runtimes
        let masterVol: Float
        let masterMuted: Bool
        switch bus {
        case .monitor: masterVol = masterVolMonitor; masterMuted = masterMuteMonitor
        case .stream:  masterVol = masterVolStream;  masterMuted = masterMuteStream
        case .micFX:   masterVol = masterVolMicFX;   masterMuted = masterMuteMicFX
        }
        let targetFill = max(256, bufferFrames * 3)
        stateLock.unlock()

        if !masterMuted {
            let anySolo = activeRuntimes.contains { $0.model.solo }
            for rt in activeRuntimes {
                let ring: OpaquePointer
                switch bus {
                case .monitor: ring = rt.ringMonitor
                case .stream:  ring = rt.ringStream
                case .micFX:   ring = rt.ringMicFX
                }
                let muted = rt.model.isMuted(for: bus) || (anySolo && !rt.model.solo)
                let gain = muted ? 0.0 : (rt.model.volume(for: bus) * masterVol)
                _ = vox_ring_read_add_adaptive(ring, mixL, mixR, UInt32(frames), gain, gain, targetFill)
            }
        }

        // Mix VoiceLab A/B & live preset audition playback into Monitor bus (respecting Monitor master volume & mute)
        if bus == .monitor {
            let monGain: Float = masterMuted ? 0.0 : masterVol
            voiceLab.mixPlayback(left: mixL, right: mixR, frames: frames, gain: monGain)
        }

        // Soft clip master safety & measure bus meters
        for i in 0..<frames {
            mixL[i] = max(-0.995, min(0.995, mixL[i]))
            mixR[i] = max(-0.995, min(0.995, mixR[i]))
        }
        let meterDSP: OpaquePointer
        switch bus {
        case .monitor: meterDSP = busMeterMonitor
        case .stream:  meterDSP = busMeterStream
        case .micFX:   meterDSP = busMeterMicFX
        }
        vox_dsp_process_stereo(meterDSP, mixL, mixR, UInt32(frames))

        // Write to CoreAudio output buffer
        if isInterleaved {
            let dst = firstPtr.assumingMemoryBound(to: Float.self)
            if outCh == 1 {
                for i in 0..<frames { dst[i] = 0.5 * (mixL[i] + mixR[i]) }
            } else {
                for i in 0..<frames {
                    dst[i * outCh] = mixL[i]
                    dst[i * outCh + 1] = mixR[i]
                    for c in 2..<outCh { dst[i * outCh + c] = 0 }
                }
            }
        } else {
            if let d0 = abl[0].mData { memcpy(d0, mixL, frames * 4) }
            if abl.count >= 2, let d1 = abl[1].mData { memcpy(d1, mixR, frames * 4) }
        }

        if bus == .monitor {
            let elapsed = CFAbsoluteTimeGetCurrent() - t0
            let budget = Double(frames) / sampleRate
            let pct = min(100.0, (elapsed / max(1e-6, budget)) * 100.0)
            cpuLoadPercent = cpuLoadPercent * 0.9 + pct * 0.1
            if elapsed > budget { xrunCount += 1 }
        }
    }

    public func readAllMeters() -> (channels: [String: MeterData], buses: [BusID: MeterData]) {
        let activeRuntimes = stateLock.withLock { runtimes }
        var chMeters: [String: MeterData] = [:]
        for rt in activeRuntimes { chMeters[rt.channelID] = rt.readMeters() }
        var monSnap = VoxMeterSnapshot(), strSnap = VoxMeterSnapshot(), mfxSnap = VoxMeterSnapshot()
        vox_dsp_read_meters(busMeterMonitor, &monSnap)
        vox_dsp_read_meters(busMeterStream,  &strSnap)
        vox_dsp_read_meters(busMeterMicFX,   &mfxSnap)
        return (
            channels: chMeters,
            buses: [
                .monitor: MeterData.fromC(monSnap),
                .stream:  MeterData.fromC(strSnap),
                .micFX:   MeterData.fromC(mfxSnap)
            ]
        )
    }

    public struct ChannelRuntimeStatus {
        public let sourceRunning: Bool
        public let ioCallbacks: UInt64
        public let activeBufferFrames: UInt32
        public let sampleRate: Double
        public let monitorUnderruns: UInt32
        public let monitorOverruns: UInt32
        public let micFXUnderruns: UInt32
        public let micFXOverruns: UInt32
        public let streamUnderruns: UInt32
        public let streamOverruns: UInt32
    }

    public func channelRuntimeStatuses() -> [String: ChannelRuntimeStatus] {
        let activeRuntimes = stateLock.withLock { runtimes }
        var result: [String: ChannelRuntimeStatus] = [:]
        for rt in activeRuntimes {
            let running: Bool
            switch rt.model.kind {
            case .hardwareInput:
                running = (rt.hwDeviceID != kAudioObjectUnknown && rt.hwIOProcID != nil)
            case .appTap:
                running = (rt.processTap?.isRunning == true)
            }
            result[rt.channelID] = ChannelRuntimeStatus(
                sourceRunning: running,
                ioCallbacks: rt.ioCallbackCount,
                activeBufferFrames: rt.activeBufferFrames,
                sampleRate: rt.activeSampleRate,
                monitorUnderruns: vox_ring_underruns(rt.ringMonitor),
                monitorOverruns: vox_ring_overruns(rt.ringMonitor),
                micFXUnderruns: vox_ring_underruns(rt.ringMicFX),
                micFXOverruns: vox_ring_overruns(rt.ringMicFX),
                streamUnderruns: vox_ring_underruns(rt.ringStream),
                streamOverruns: vox_ring_overruns(rt.ringStream)
            )
        }
        return result
    }

    public func capturePluginStates(forChannel channelID: String) -> [String: String] {
        guard let rt = stateLock.withLock({ runtimes.first { $0.channelID == channelID } }) else { return [:] }
        return rt.capturePluginStates()
    }

    public func capturePluginChainSnapshots(forChannel channelID: String) -> [VoiceLabPluginSnapshot] {
        guard let rt = stateLock.withLock({ runtimes.first { $0.channelID == channelID } }) else { return [] }
        return rt.capturePluginChainSnapshots()
    }

    public func activeSampleRate(forChannel channelID: String) -> Double {
        stateLock.withLock { runtimes.first { $0.channelID == channelID }?.activeSampleRate ?? sampleRate }
    }

    func registerRuntimeForTesting(_ rt: ChannelRuntime) {
        stateLock.withLock {
            runtimes.removeAll { $0.channelID == rt.channelID }
            runtimes.append(rt)
        }
    }

    public var estimatedLatencyMs: Double {
        (Double(bufferFrames) / sampleRate) * 1000.0 * 2.0
    }
}
