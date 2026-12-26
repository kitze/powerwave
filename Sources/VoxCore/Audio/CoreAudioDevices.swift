import Foundation
import CoreAudio
import AppKit

public struct CoreAudioDeviceInfo: Identifiable, Hashable {
    public var id: String { uid }
    public let objectID: AudioDeviceID
    public let uid: String
    public let name: String
    public let manufacturer: String
    public let inputChannels: Int
    public let outputChannels: Int
    public let sampleRate: Double
    public let isVirtual: Bool

    public var isVoxCoreVirtual: Bool {
        uid.hasPrefix("com.kitze.voxcore.driver.")
    }
}

public struct RunningAudioApp: Identifiable, Hashable {
    public var id: String { bundleID }
    public let bundleID: String
    public let name: String
    public let pid: pid_t
    public let isActiveAudio: Bool
}

public enum CoreAudioDevices {
    public static let micFXDeviceUID  = "com.kitze.voxcore.driver.micfx"
    public static let streamDeviceUID = "com.kitze.voxcore.driver.stream"

    public static func allDevices() -> [CoreAudioDeviceInfo] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize) == noErr else {
            return []
        }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize, &ids) == noErr else {
            return []
        }
        return ids.compactMap { inspectDevice($0) }
    }

    public static func inputDevices() -> [CoreAudioDeviceInfo] {
        allDevices().filter { $0.inputChannels > 0 && !$0.isVoxCoreVirtual }
    }

    public static func outputDevices() -> [CoreAudioDeviceInfo] {
        allDevices().filter { $0.outputChannels > 0 && !$0.isVoxCoreVirtual }
    }

    public static func device(forUID uid: String) -> CoreAudioDeviceInfo? {
        allDevices().first { $0.uid == uid }
    }

    public static func defaultDeviceUID(isInput: Bool) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var devID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID) == noErr,
              devID != 0 else { return nil }
        return stringProperty(devID, selector: kAudioDevicePropertyDeviceUID)
    }

    @discardableResult
    public static func setNominalSampleRate(_ deviceID: AudioDeviceID, rate: Double) -> OSStatus {
        if let current = currentSampleRate(deviceID), abs(current - rate) <= 1.0 {
            return noErr
        }
        var sr = rate
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<Double>.size), &sr)
    }

    public static func currentSampleRate(_ deviceID: AudioDeviceID) -> Double? {
        var sr: Double = 0
        var size = UInt32(MemoryLayout<Double>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &sr) == noErr, sr > 0 else {
            return nil
        }
        return sr
    }

    public static func bufferFrameSizeRange(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> ClosedRange<UInt32>? {
        let scopes: [AudioObjectPropertyScope] = [scope, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyScopeInput, kAudioObjectPropertyScopeOutput]
        for s in scopes {
            var range = AudioValueRange()
            var size = UInt32(MemoryLayout<AudioValueRange>.size)
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyBufferFrameSizeRange,
                mScope: s,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &range) == noErr,
               range.mMinimum >= 1, range.mMaximum >= range.mMinimum {
                return UInt32(range.mMinimum)...UInt32(range.mMaximum)
            }
        }
        return nil
    }

    public static func actualBufferFrameSize(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        let scopes: [AudioObjectPropertyScope] = [scope, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyScopeInput, kAudioObjectPropertyScopeOutput]
        for s in scopes {
            var val: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyBufferFrameSize,
                mScope: s,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &val) == noErr, val > 0 {
                return val
            }
        }
        return nil
    }

    @discardableResult
    public static func setBufferFrameSize(_ deviceID: AudioDeviceID, frames: UInt32) -> UInt32 {
        var target = frames
        if let range = bufferFrameSizeRange(deviceID) {
            target = min(max(frames, range.lowerBound), range.upperBound)
        }
        let scopes: [AudioObjectPropertyScope] = [
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyScopeInput,
            kAudioObjectPropertyScopeOutput
        ]
        for scope in scopes {
            var val = target
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyBufferFrameSize,
                mScope: scope,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &val)
        }
        return actualBufferFrameSize(deviceID) ?? target
    }

    public static func isDeviceAlive(_ deviceID: AudioDeviceID) -> Bool {
        guard deviceID != kAudioObjectUnknown else { return false }
        var alive: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let err = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &alive)
        return err == noErr && alive != 0
    }

    public static func isDeviceRunning(_ deviceID: AudioDeviceID) -> Bool {
        guard deviceID != kAudioObjectUnknown else { return false }
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunning,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let err = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &running)
        return err == noErr && running != 0
    }

    /// Stable snapshot of non-private/non-tap devices used to detect real topology changes
    public static func deviceTopologySignature() -> [String] {
        allDevices()
            .filter { !$0.uid.hasPrefix("com.kitze.voxcore.tap.") }
            .map { "\($0.uid)|\($0.objectID)|\($0.inputChannels)|\($0.outputChannels)" }
            .sorted()
    }

    public static func streamChannelCount(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let listPtr = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return listPtr.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    public static func inspectDevice(_ deviceID: AudioDeviceID) -> CoreAudioDeviceInfo? {
        guard let uid = stringProperty(deviceID, selector: kAudioDevicePropertyDeviceUID),
              let name = stringProperty(deviceID, selector: kAudioObjectPropertyName) else {
            return nil
        }
        let mfg = stringProperty(deviceID, selector: kAudioObjectPropertyManufacturer) ?? ""
        let inCh = streamChannelCount(deviceID, scope: kAudioObjectPropertyScopeInput)
        let outCh = streamChannelCount(deviceID, scope: kAudioObjectPropertyScopeOutput)

        var sr: Double = 48000
        var srSize = UInt32(MemoryLayout<Double>.size)
        var srAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(deviceID, &srAddr, 0, nil, &srSize, &sr)

        var transport: UInt32 = 0
        var tSize = UInt32(MemoryLayout<UInt32>.size)
        var tAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(deviceID, &tAddr, 0, nil, &tSize, &transport)
        let isVirtual = (transport == kAudioDeviceTransportTypeVirtual || transport == kAudioDeviceTransportTypeAggregate)

        return CoreAudioDeviceInfo(
            objectID: deviceID,
            uid: uid,
            name: name,
            manufacturer: mfg,
            inputChannels: inCh,
            outputChannels: outCh,
            sampleRate: sr,
            isVirtual: isVirtual
        )
    }

    public static func stringProperty(_ objID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objID, &addr, 0, nil, &size, &cfStr)
        guard status == noErr, let s = cfStr?.takeRetainedValue() else { return nil }
        return s as String
    }

    // CoreAudio Process Object enumeration for native Process Taps
    public static func audioProcessObjectIDs(forBundleID targetBundleID: String) -> [AudioObjectID] {
        audioProcessObjectIDs(forBundleIDs: [targetBundleID])
    }

    public static func audioProcessObjectIDs(forBundleIDs targetBundleIDs: [String]) -> [AudioObjectID] {
        let targets = Set(targetBundleIDs.filter { !$0.isEmpty })
        guard !targets.isEmpty else { return [] }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objs = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &objs) == noErr else {
            return []
        }
        var matched: [AudioObjectID] = []
        for obj in objs {
            if let bid = stringProperty(obj, selector: kAudioProcessPropertyBundleID),
               targets.contains(bid) {
                matched.append(obj)
            }
        }
        return matched
    }

    public static func activeAudioBundleIDs() -> Set<String> {
        var result = Set<String>()
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr, size > 0 else {
            return result
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objs = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &objs) == noErr else {
            return result
        }
        for obj in objs {
            if let bid = stringProperty(obj, selector: kAudioProcessPropertyBundleID), !bid.isEmpty {
                result.insert(bid)
            }
        }
        return result
    }

    public static func runningAppsForTapping() -> [RunningAudioApp] {
        let activeBids = activeAudioBundleIDs()
        let selfBid = Bundle.main.bundleIdentifier ?? "com.kitze.voxcore"
        var seen = Set<String>()
        var apps: [RunningAudioApp] = []

        for app in NSWorkspace.shared.runningApplications {
            guard let bid = app.bundleIdentifier,
                  let rawName = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawName.isEmpty,
                  !bid.isEmpty,
                  !bid.hasSuffix("UIService"),
                  bid != selfBid,
                  !seen.contains(bid) else { continue }
            let isAudio = activeBids.contains(bid)
            if app.activationPolicy == .regular || isAudio {
                seen.insert(bid)
                apps.append(RunningAudioApp(bundleID: bid, name: rawName, pid: app.processIdentifier, isActiveAudio: isAudio))
            }
        }

        // Always offer popular apps even if closed (macOS 26+ bundleID tap restores automatically on launch!)
        let favorites: [(String, String)] = [
            ("com.spotify.client", "Spotify"),
            ("com.kitze.freedeck", "Freedeck"),
            ("com.google.Chrome", "Google Chrome"),
            ("com.hnc.Discord", "Discord"),
            ("com.apple.Music", "Apple Music"),
            ("com.obsproject.obs-studio", "OBS")
        ]
        for (bid, name) in favorites where !seen.contains(bid) {
            apps.append(RunningAudioApp(bundleID: bid, name: name, pid: 0, isActiveAudio: false))
        }

        return apps.sorted { a, b in
            if a.isActiveAudio != b.isActiveAudio { return a.isActiveAudio }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}
