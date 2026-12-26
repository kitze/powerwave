import Foundation
import AVFoundation
import AudioToolbox
import CoreAudioKit
import AppKit
import CVST3Host

private final class PluginWindowDelegate: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

private struct VST3StateEnvelope: Codable {
    let componentBase64: String?
    let controllerBase64: String?
}

public struct PluginParameterInfo: Codable, Equatable, Identifiable {
    public let id: UInt64
    public let identifier: String
    public let name: String
    public let value: Double
    public let minValue: Double
    public let maxValue: Double
    public let unit: String
    public let valueStrings: [String]?

    public init(
        id: UInt64,
        identifier: String,
        name: String,
        value: Double,
        minValue: Double,
        maxValue: Double,
        unit: String,
        valueStrings: [String]? = nil
    ) {
        self.id = id
        self.identifier = identifier
        self.name = name
        self.value = value
        self.minValue = minValue
        self.maxValue = maxValue
        self.unit = unit
        self.valueStrings = valueStrings
    }
}

/// Real-time lock-free Audio Unit (`.component`) and VST3 (`.vst3`) plugin host.
/// Supports ALL macOS Audio Units (Elgato Marketplace AUs, standalone Voice Focus AU,
/// Apple Neural Engine AUSoundIsolation, FabFilter, TDR Nova, etc.) + VST3 plugins,
/// complete with native interactive Cocoa plugin GUI windows and state persistence.
public final class HostedPluginInstance {
    public let slotID: String
    public let info: AvailablePlugin
    public var bypassed: Bool = false
    public var onWindowClosed: (() -> Void)?
    public private(set) var lastRenderStatus: OSStatus = noErr

    // AudioUnit backend
    public private(set) var auUnit: AUAudioUnit?
    private var auRenderBlock: AURenderBlock?
    private var loadedSampleRate: Double = 48000
    private var sampleTime: Double = 0
    private var auScratchL = [Float](repeating: 0, count: 4096)
    private var auScratchR = [Float](repeating: 0, count: 4096)
    private let outBufferList: UnsafeMutableAudioBufferListPointer

    // VST3 backend
    private var vst3Handle: OpaquePointer?

    // Native GUI window
    private var uiWindow: NSWindow?
    private var uiWindowDelegate: PluginWindowDelegate?

    public init(slotID: String, info: AvailablePlugin, bypassed: Bool = false) {
        self.slotID = slotID
        self.info = info
        self.bypassed = bypassed
        self.outBufferList = AudioBufferList.allocate(maximumBuffers: 2)
    }

    deinit {
        closeUI()
        unload()
        free(outBufferList.unsafeMutablePointer)
    }

    public func load(sampleRate: Double = 48000, maxFrames: UInt32 = 1024, stateBase64: String? = nil) async -> Bool {
        self.loadedSampleRate = sampleRate > 8000 ? sampleRate : 48000
        switch info.format {
        case .audioUnit:
            guard let t = info.componentType,
                  let st = info.componentSubType,
                  let mfg = info.componentManufacturer else { return false }
            let desc = AudioComponentDescription(
                componentType: t,
                componentSubType: st,
                componentManufacturer: mfg,
                componentFlags: 0,
                componentFlagsMask: 0
            )
            do {
                let unit = try await AUAudioUnit.instantiate(with: desc, options: [])
                let stereoFmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)
                let monoFmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)

                if unit.inputBusses.count > 0 {
                    if let f = stereoFmt {
                        if (try? unit.inputBusses[0].setFormat(f)) == nil, let m = monoFmt {
                            try? unit.inputBusses[0].setFormat(m)
                        }
                    }
                    unit.inputBusses[0].isEnabled = true
                }
                if unit.outputBusses.count > 0 {
                    if let f = stereoFmt {
                        if (try? unit.outputBusses[0].setFormat(f)) == nil, let m = monoFmt {
                            try? unit.outputBusses[0].setFormat(m)
                        }
                    }
                    unit.outputBusses[0].isEnabled = true
                }

                unit.maximumFramesToRender = max(maxFrames, 1024)

                if let b64 = stateBase64, let data = Data(base64Encoded: b64) {
                    let rawObj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                    if let plist = rawObj as? [String: Any] {
                        unit.fullState = plist
                    }
                } else if info.isAppleSoundIsolation, let tree = unit.parameterTree {
                    // Default AUSoundIsolation to "Voice" mode (1.0)
                    if let modeParam = tree.parameter(withAddress: 1) {
                        modeParam.value = 1.0
                    }
                }

                try unit.allocateRenderResources()
                self.auUnit = unit
                self.auRenderBlock = unit.renderBlock
                self.lastRenderStatus = noErr
                return true
            } catch {
                NSLog("[VoxCore] Failed to load AU %@: %@", info.name, error.localizedDescription)
                return false
            }

        case .vst3:
            guard let path = info.vst3BundlePath, let cid = info.vst3ClassIDHex else { return false }
            let handle = path.withCString { p in
                cid.withCString { c in
                    vox_vst3_create(p, c, sampleRate, Int32(max(maxFrames, 1024)))
                }
            }
            guard let handle = handle else { return false }
            self.vst3Handle = handle
            if let b64 = stateBase64 {
                restoreVST3StateBase64(b64)
            }
            return true
        }
    }

    public func unload() {
        auRenderBlock = nil
        auUnit?.deallocateRenderResources()
        auUnit = nil
        if let h = vst3Handle {
            vox_vst3_destroy(h)
            vst3Handle = nil
        }
    }

    public func captureStateBase64() -> String? {
        switch info.format {
        case .audioUnit:
            guard let state = auUnit?.fullState else { return nil }
            guard let data = try? PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0) else {
                return nil
            }
            return data.base64EncodedString()

        case .vst3:
            guard let h = vst3Handle else { return nil }
            var compPtr: UnsafeMutablePointer<UInt8>?
            var compLen: Int = 0
            let hasComp = vox_vst3_get_component_state(h, &compPtr, &compLen)
            var compB64: String?
            if hasComp, let p = compPtr, compLen > 0 {
                compB64 = Data(bytes: p, count: compLen).base64EncodedString()
                vox_vst3_free_buffer(p)
            }

            var ctrlPtr: UnsafeMutablePointer<UInt8>?
            var ctrlLen: Int = 0
            let hasCtrl = vox_vst3_get_controller_state(h, &ctrlPtr, &ctrlLen)
            var ctrlB64: String?
            if hasCtrl, let p = ctrlPtr, ctrlLen > 0 {
                ctrlB64 = Data(bytes: p, count: ctrlLen).base64EncodedString()
                vox_vst3_free_buffer(p)
            }

            guard compB64 != nil || ctrlB64 != nil else { return nil }
            let env = VST3StateEnvelope(componentBase64: compB64, controllerBase64: ctrlB64)
            guard let json = try? JSONEncoder().encode(env) else { return nil }
            return json.base64EncodedString()
        }
    }

    private func restoreVST3StateBase64(_ b64: String) {
        guard let h = vst3Handle,
              let json = Data(base64Encoded: b64),
              let env = try? JSONDecoder().decode(VST3StateEnvelope.self, from: json) else { return }
        let compData = env.componentBase64.flatMap { Data(base64Encoded: $0) }
        let ctrlData = env.controllerBase64.flatMap { Data(base64Encoded: $0) }
        if let cd = compData, let kd = ctrlData {
            cd.withUnsafeBytes { cRaw in
                kd.withUnsafeBytes { kRaw in
                    _ = vox_vst3_set_state(
                        h,
                        cRaw.bindMemory(to: UInt8.self).baseAddress, cd.count,
                        kRaw.bindMemory(to: UInt8.self).baseAddress, kd.count
                    )
                }
            }
        } else if let cd = compData {
            cd.withUnsafeBytes { cRaw in
                _ = vox_vst3_set_state(h, cRaw.bindMemory(to: UInt8.self).baseAddress, cd.count, nil, 0)
            }
        } else if let kd = ctrlData {
            kd.withUnsafeBytes { kRaw in
                _ = vox_vst3_set_state(h, nil, 0, kRaw.bindMemory(to: UInt8.self).baseAddress, kd.count)
            }
        }
    }

    public var latencySeconds: Double {
        if let unit = auUnit {
            return max(0.0, unit.latency)
        }
        if let h = vst3Handle {
            let samples = Double(vox_vst3_get_latency_samples(h))
            return max(0.0, samples / max(8000.0, loadedSampleRate))
        }
        return 0.0
    }

    public var latencyMs: Double {
        latencySeconds * 1000.0
    }

    public func detailedParameters() -> [PluginParameterInfo] {
        var list: [PluginParameterInfo] = []
        switch info.format {
        case .audioUnit:
            guard let params = auUnit?.parameterTree?.allParameters else { return list }
            for p in params {
                let unitStr = p.unitName ?? ""
                list.append(PluginParameterInfo(
                    id: p.address,
                    identifier: p.identifier,
                    name: p.displayName.isEmpty ? p.identifier : p.displayName,
                    value: Double(p.value),
                    minValue: Double(p.minValue),
                    maxValue: Double(p.maxValue),
                    unit: unitStr,
                    valueStrings: p.valueStrings
                ))
            }
        case .vst3:
            guard let h = vst3Handle else { return list }
            let count = Int(vox_vst3_get_parameter_count(h))
            guard count > 0 else { return list }
            var titleBuf = [CChar](repeating: 0, count: 256)
            for i in 0..<min(count, 512) {
                var id: UInt32 = 0
                var norm: Double = 0
                if vox_vst3_get_parameter(h, Int32(i), &id, &titleBuf, titleBuf.count, &norm) {
                    let name = String(cString: titleBuf)
                    let display = name.isEmpty ? "Param \(id)" : name
                    list.append(PluginParameterInfo(
                        id: UInt64(id),
                        identifier: "vst3:\(id)",
                        name: display,
                        value: norm,
                        minValue: 0.0,
                        maxValue: 1.0,
                        unit: "norm",
                        valueStrings: nil
                    ))
                }
            }
        }
        return list
    }

    @discardableResult
    public func setParameter(address: UInt64?, identifierOrName: String?, value: Double) -> PluginParameterInfo? {
        switch info.format {
        case .audioUnit:
            guard let tree = auUnit?.parameterTree else { return nil }
            let target: AUParameter?
            if let addr = address, let p = tree.parameter(withAddress: addr) {
                target = p
            } else if let key = identifierOrName?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
                let lower = key.lowercased()
                target = tree.allParameters.first { $0.identifier.lowercased() == lower || $0.displayName.lowercased() == lower }
                    ?? tree.allParameters.first { $0.displayName.lowercased().contains(lower) || $0.identifier.lowercased().contains(lower) }
            } else {
                target = nil
            }
            guard let param = target else { return nil }
            let clamped = max(Double(param.minValue), min(Double(param.maxValue), value))
            param.value = Float(clamped)
            return PluginParameterInfo(
                id: param.address,
                identifier: param.identifier,
                name: param.displayName.isEmpty ? param.identifier : param.displayName,
                value: Double(param.value),
                minValue: Double(param.minValue),
                maxValue: Double(param.maxValue),
                unit: param.unitName ?? "",
                valueStrings: param.valueStrings
            )

        case .vst3:
            guard let h = vst3Handle else { return nil }
            let all = detailedParameters()
            let target: PluginParameterInfo?
            if let addr = address, let match = all.first(where: { $0.id == addr }) {
                target = match
            } else if let key = identifierOrName?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
                let lower = key.lowercased()
                target = all.first { $0.identifier.lowercased() == lower || $0.name.lowercased() == lower }
                    ?? all.first { $0.name.lowercased().contains(lower) }
            } else {
                target = nil
            }
            guard let param = target else { return nil }
            let clamped = max(0.0, min(1.0, value))
            guard vox_vst3_set_parameter(h, UInt32(param.id), clamped) else { return nil }
            return PluginParameterInfo(
                id: param.id,
                identifier: param.identifier,
                name: param.name,
                value: clamped,
                minValue: 0.0,
                maxValue: 1.0,
                unit: "norm",
                valueStrings: nil
            )
        }
    }

    @MainActor
    public var isUIOpen: Bool {
        uiWindow?.isVisible == true
    }

    @MainActor
    public func setUIOpen(_ open: Bool) {
        if open {
            openUI()
        } else {
            closeUI()
        }
    }

    public func captureReadableParameters() -> [String: Double] {
        var result: [String: Double] = [:]
        switch info.format {
        case .audioUnit:
            guard let params = auUnit?.parameterTree?.allParameters else { return result }
            for p in params {
                let baseName = p.displayName.isEmpty ? p.identifier : p.displayName
                if result[baseName] == nil {
                    result[baseName] = Double(p.value)
                } else {
                    result["\(baseName) (\(p.address))"] = Double(p.value)
                }
            }
        case .vst3:
            guard let h = vst3Handle else { return result }
            let count = Int(vox_vst3_get_parameter_count(h))
            guard count > 0 else { return result }
            var titleBuf = [CChar](repeating: 0, count: 256)
            for i in 0..<min(count, 512) {
                var id: UInt32 = 0
                var norm: Double = 0
                if vox_vst3_get_parameter(h, Int32(i), &id, &titleBuf, titleBuf.count, &norm) {
                    let name = String(cString: titleBuf)
                    let key = name.isEmpty ? "Param \(id)" : name
                    result[key] = norm
                }
            }
        }
        return result
    }

    /// Maps a normalized `[0...1]` control value to the plugin's primary wet/mix/strength parameter.
    /// For Apple `AUSoundIsolation` (`aufx:vois:appl`), `Wet/Dry Mix` spans `[-100...100]` where
    /// `0.0` is dry and `+100.0` is 100% isolated voice (negative isolates background noise!).
    public func setFirstParameterNormalized(_ value: Float) {
        guard let tree = auUnit?.parameterTree else { return }
        let clamped = max(0.0, min(1.0, value))

        if info.isAppleSoundIsolation {
            if let modeParam = tree.parameter(withAddress: 1) {
                modeParam.value = 1.0 // "Voice"
            }
            if let mixParam = tree.parameter(withAddress: 0) {
                mixParam.value = clamped * max(1.0, mixParam.maxValue)
                return
            }
        }

        for param in tree.allParameters {
            let key = param.displayName.lowercased()
            if key.contains("wet") || key.contains("mix") || key.contains("amount") || key.contains("strength") {
                if param.minValue < 0 && param.maxValue > 0 {
                    param.value = clamped * param.maxValue
                } else {
                    param.value = param.minValue + (param.maxValue - param.minValue) * clamped
                }
                return
            }
        }
        if let first = tree.allParameters.first {
            first.value = first.minValue + (first.maxValue - first.minValue) * clamped
        }
    }

    /// Real-time audio thread processing (zero heap allocations!)
    public func processStereo(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: UInt32) {
        guard !bypassed, frames > 0, frames <= 4096 else { return }

        if let renderBlock = auRenderBlock {
            let byteCount = Int(frames) * MemoryLayout<Float>.size
            auScratchL.withUnsafeMutableBufferPointer { inL in
                auScratchR.withUnsafeMutableBufferPointer { inR in
                    memcpy(inL.baseAddress!, left, byteCount)
                    memcpy(inR.baseAddress!, right, byteCount)

                    var flags = AudioUnitRenderActionFlags()
                    var ts = AudioTimeStamp()
                    ts.mFlags = .sampleTimeValid
                    ts.mSampleTime = sampleTime
                    sampleTime += Double(frames)

                    outBufferList[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(byteCount), mData: left)
                    outBufferList[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(byteCount), mData: right)

                    let inLPtr = inL.baseAddress!
                    let inRPtr = inR.baseAddress!

                    let status = renderBlock(
                        &flags,
                        &ts,
                        frames,
                        0,
                        outBufferList.unsafeMutablePointer,
                        { _, _, frameCount, _, ioData in
                            let abl = UnsafeMutableAudioBufferListPointer(ioData)
                            let nBytes = Int(frameCount) * MemoryLayout<Float>.size
                            if abl.count >= 2 {
                                if let d0 = abl[0].mData { memcpy(d0, inLPtr, nBytes) }
                                if let d1 = abl[1].mData { memcpy(d1, inRPtr, nBytes) }
                            } else if abl.count == 1, let d0 = abl[0].mData {
                                memcpy(d0, inLPtr, nBytes)
                            }
                            return noErr
                        }
                    )
                    lastRenderStatus = status
                    if status != noErr {
                        // Fail safe: restore dry audio rather than glitching
                        memcpy(left, inLPtr, byteCount)
                        memcpy(right, inRPtr, byteCount)
                    }
                }
            }
        } else if let h = vst3Handle {
            vox_vst3_process(h, left, right, Int32(frames))
        }
    }

    @MainActor
    public func openUI() {
        if let existing = uiWindow {
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let delegate = PluginWindowDelegate()
        delegate.onClose = { [weak self] in
            self?.onWindowClosed?()
        }
        self.uiWindowDelegate = delegate

        switch info.format {
        case .audioUnit:
            guard let unit = auUnit else { return }
            unit.requestViewController { [weak self] vc in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    let controller: NSViewController
                    if let customVC = vc {
                        controller = customVC
                    } else {
                        let generic = AUGenericViewController()
                        generic.auAudioUnit = unit
                        controller = generic
                    }
                    let size = controller.preferredContentSize.width > 40 ? controller.preferredContentSize : NSSize(width: 560, height: 400)
                    let win = NSWindow(
                        contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.titled, .closable, .resizable, .miniaturizable],
                        backing: .buffered,
                        defer: false
                    )
                    win.title = "\(self.info.vendor) — \(self.info.name)"
                    win.contentViewController = controller
                    win.isReleasedWhenClosed = false
                    win.delegate = self.uiWindowDelegate
                    win.center()
                    win.makeKeyAndOrderFront(nil)
                    self.uiWindow = win
                }
            }

        case .vst3:
            guard let h = vst3Handle else { return }
            let hostView = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 480))
            var w: Int32 = 720
            var ht: Int32 = 480
            let attached = vox_vst3_attach_view(h, Unmanaged.passUnretained(hostView).toOpaque(), &w, &ht)
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: max(320, Int(w)), height: max(200, Int(ht))),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.title = "\(info.vendor) — \(info.name) (VST3)"
            if attached {
                hostView.frame = NSRect(x: 0, y: 0, width: Int(w), height: Int(ht))
                win.contentView = hostView
            }
            win.isReleasedWhenClosed = false
            win.delegate = self.uiWindowDelegate
            win.center()
            win.makeKeyAndOrderFront(nil)
            self.uiWindow = win
        }
    }

    public func closeUI() {
        if let h = vst3Handle {
            vox_vst3_detach_view(h)
        }
        DispatchQueue.main.async { [weak self] in
            self?.uiWindow?.close()
            self?.uiWindow = nil
            self?.uiWindowDelegate = nil
        }
    }
}

public extension AvailablePlugin {
    var isAppleSoundIsolation: Bool {
        id == "au:aufx:vois:appl" ||
            (componentType == kAudioUnitType_Effect
                && componentSubType == PluginScanner.fourCC("vois")
                && componentManufacturer == kAudioUnitManufacturer_Apple)
    }

    var componentIdentifierString: String {
        switch format {
        case .audioUnit:
            return id
        case .vst3:
            return vst3ClassIDHex.map { "vst3:\($0)" } ?? id
        }
    }
}

public enum PluginScanner {
    /// Returns Apple's built-in Neural Engine Voice Isolation AU (`AUSoundIsolation`)
    public static func appleSoundIsolationPlugin() -> AvailablePlugin {
        AvailablePlugin(
            id: "au:aufx:vois:appl",
            name: "AUSoundIsolation (Neural Engine)",
            vendor: "Apple",
            format: .audioUnit,
            componentType: kAudioUnitType_Effect,
            componentSubType: fourCC("vois"),
            componentManufacturer: kAudioUnitManufacturer_Apple
        )
    }

    public static func scanAll() -> [AvailablePlugin] {
        var found: [AvailablePlugin] = []

        // 1. Scan all macOS Audio Units (Effect + MusicEffect)
        let types: [OSType] = [kAudioUnitType_Effect, kAudioUnitType_MusicEffect]
        for type in types {
            let desc = AudioComponentDescription(
                componentType: type,
                componentSubType: 0,
                componentManufacturer: 0,
                componentFlags: 0,
                componentFlagsMask: 0
            )
            let comps = AVAudioUnitComponentManager.shared().components(matching: desc)
            for c in comps {
                let d = c.audioComponentDescription
                let uid = "au:\(d.componentType):\(d.componentSubType):\(d.componentManufacturer)"
                found.append(AvailablePlugin(
                    id: uid,
                    name: c.name,
                    vendor: c.manufacturerName,
                    format: .audioUnit,
                    componentType: d.componentType,
                    componentSubType: d.componentSubType,
                    componentManufacturer: d.componentManufacturer
                ))
            }
        }

        // 2. Scan VST3 bundles in system + user plugin dirs
        let vstDirs = [
            "/Library/Audio/Plug-Ins/VST3",
            (NSHomeDirectory() as NSString).appendingPathComponent("Library/Audio/Plug-Ins/VST3")
        ]
        let fm = FileManager.default
        for dir in vstDirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".vst3") {
                let fullPath = (dir as NSString).appendingPathComponent(item)
                var infos = [VoxVST3PluginInfo](repeating: VoxVST3PluginInfo(), count: 16)
                let count = fullPath.withCString { p in
                    vox_vst3_scan_bundle(p, &infos, 16)
                }
                for i in 0..<Int(count) {
                    let info = infos[i]
                    let name = withUnsafePointer(to: info.name) {
                        $0.withMemoryRebound(to: CChar.self, capacity: 128) { String(cString: $0) }
                    }
                    let vendor = withUnsafePointer(to: info.vendor) {
                        $0.withMemoryRebound(to: CChar.self, capacity: 128) { String(cString: $0) }
                    }
                    let cid = withUnsafePointer(to: info.cid_hex) {
                        $0.withMemoryRebound(to: CChar.self, capacity: 33) { String(cString: $0) }
                    }
                    found.append(AvailablePlugin(
                        id: "vst3:\(cid)",
                        name: name,
                        vendor: vendor.isEmpty ? "VST3" : vendor,
                        format: .vst3,
                        vst3BundlePath: fullPath,
                        vst3ClassIDHex: cid
                    ))
                }
            }
        }

        // Deduplicate & sort: Elgato first, then Third-Party, then Apple
        var seen = Set<String>()
        let unique = found.filter { seen.insert($0.id).inserted }
        return unique.sorted { a, b in
            func rank(_ p: AvailablePlugin) -> Int {
                if p.isElgato { return 0 }
                if !p.isApple { return 1 }
                return 2
            }
            let ra = rank(a), rb = rank(b)
            if ra != rb { return ra < rb }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    public static func fourCC(_ str: String) -> OSType {
        var result: OSType = 0
        for byte in str.utf8.prefix(4) {
            result = (result << 8) | OSType(byte)
        }
        return result
    }
}
