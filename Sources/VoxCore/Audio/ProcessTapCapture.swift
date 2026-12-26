import Foundation
import CoreAudio
import CVoxDSP

/// Captures per-app audio natively using macOS CoreAudio Process Taps
/// (AudioHardwareCreateProcessTap + CATapDescription + Private Aggregate Device).
/// Zero Rogue Amoeba / ACE / ARK dependencies!
public final class ProcessTapCapture {
    public let bundleIDs: [String]
    public var bundleID: String { bundleIDs.first ?? "" }
    public let appName: String
    public private(set) var isRunning: Bool = false
    public private(set) var lastError: String?

    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?
    private let ringBuffer: OpaquePointer // VoxRingBuffer*
    private let onFrames: ((UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, UInt32) -> Void)?

    // Scratch buffers owned solely by the tap IO thread
    private var scratchL = [Float](repeating: 0, count: 4096)
    private var scratchR = [Float](repeating: 0, count: 4096)

    public convenience init(
        bundleID: String,
        appName: String,
        ringCapacity: UInt32 = 8192,
        onFrames: ((UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, UInt32) -> Void)? = nil
    ) {
        self.init(bundleIDs: [bundleID], appName: appName, ringCapacity: ringCapacity, onFrames: onFrames)
    }

    public init(
        bundleIDs: [String],
        appName: String,
        ringCapacity: UInt32 = 8192,
        onFrames: ((UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, UInt32) -> Void)? = nil
    ) {
        var seen = Set<String>()
        self.bundleIDs = bundleIDs.filter { !$0.isEmpty && seen.insert($0).inserted }
        self.appName = appName
        self.ringBuffer = vox_ring_create(ringCapacity)!
        self.onFrames = onFrames
    }

    deinit {
        stop()
        vox_ring_destroy(ringBuffer)
    }

    public func readStereo(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: UInt32) -> UInt32 {
        vox_ring_read(ringBuffer, left, right, frames)
    }

    public func readAndAddStereo(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: UInt32, gainL: Float, gainR: Float) -> UInt32 {
        vox_ring_read_add(ringBuffer, left, right, frames, gainL, gainR)
    }

    @discardableResult
    public func start(bufferFrames: UInt32 = 128) -> Bool {
        stop()
        lastError = nil

        guard !bundleIDs.isEmpty else {
            lastError = "No apps configured for \(appName)"
            return false
        }

        let tapDesc: CATapDescription
        if #available(macOS 26.0, *) {
            // macOS 26+/27+ native bundleIDs tapping with automatic process restore!
            tapDesc = CATapDescription()
            tapDesc.name = "PowerWave Tap (\(appName))"
            tapDesc.bundleIDs = bundleIDs
            tapDesc.isMono = false
            tapDesc.isMixdown = true
            tapDesc.isExclusive = false
            tapDesc.isPrivate = true
            tapDesc.isProcessRestoreEnabled = true
            tapDesc.muteBehavior = .mutedWhenTapped
        } else {
            let procs = CoreAudioDevices.audioProcessObjectIDs(forBundleIDs: bundleIDs)
            guard !procs.isEmpty else {
                lastError = "\(appName) has no active audio process yet"
                return false
            }
            tapDesc = CATapDescription(stereoMixdownOfProcesses: procs)
            tapDesc.name = "PowerWave Tap (\(appName))"
            tapDesc.isPrivate = true
            tapDesc.muteBehavior = .mutedWhenTapped
        }

        var createdTap: AudioObjectID = kAudioObjectUnknown
        let tapErr = AudioHardwareCreateProcessTap(tapDesc, &createdTap)
        guard tapErr == noErr, createdTap != kAudioObjectUnknown else {
            lastError = "Process tap failed (OSStatus \(tapErr)) — grant System Audio Recording permission in System Settings"
            return false
        }
        tapID = createdTap

        guard let tapUID = CoreAudioDevices.stringProperty(tapID, selector: kAudioTapPropertyUID) else {
            lastError = "Could not read tap UID"
            stop()
            return false
        }

        let aggUID = "io.kitze.powerwave.tap.\(UUID().uuidString)"
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "PowerWave Tap Aggregate (\(appName))",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true
                ]
            ]
        ]

        var aggID: AudioDeviceID = kAudioObjectUnknown
        let aggErr = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &aggID)
        guard aggErr == noErr, aggID != kAudioObjectUnknown else {
            lastError = "Aggregate device creation failed (OSStatus \(aggErr))"
            stop()
            return false
        }
        aggregateDeviceID = aggID
        CoreAudioDevices.setBufferFrameSize(aggID, frames: bufferFrames)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var procID: AudioDeviceIOProcID?
        let ioErr = AudioDeviceCreateIOProcID(aggID, { _, _, inInputData, _, _, _, clientData in
            guard let clientData = clientData else { return noErr }
            let capture = Unmanaged<ProcessTapCapture>.fromOpaque(clientData).takeUnretainedValue()
            capture.handleInput(inInputData)
            return noErr
        }, selfPtr, &procID)

        guard ioErr == noErr, let validProc = procID else {
            lastError = "IOProc creation failed (OSStatus \(ioErr))"
            stop()
            return false
        }
        ioProcID = validProc

        let startErr = AudioDeviceStart(aggID, validProc)
        guard startErr == noErr else {
            lastError = "AudioDeviceStart failed (OSStatus \(startErr))"
            stop()
            return false
        }

        isRunning = true
        return true
    }

    public func stop() {
        isRunning = false
        if aggregateDeviceID != kAudioObjectUnknown, let proc = ioProcID {
            AudioDeviceStop(aggregateDeviceID, proc)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, proc)
        }
        ioProcID = nil
        if aggregateDeviceID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
        vox_ring_clear(ringBuffer)
    }

    private func handleInput(_ inData: UnsafePointer<AudioBufferList>?) {
        guard let inData = inData else { return }
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
        guard !list.isEmpty else { return }

        let buf0 = list[0]
        guard let raw0 = buf0.mData else { return }

        let frames: Int
        if list.count >= 2, let raw1 = list[1].mData {
            // Non-interleaved stereo Float32
            frames = min(Int(buf0.mDataByteSize) / MemoryLayout<Float>.size, scratchL.count)
            let p0 = raw0.assumingMemoryBound(to: Float.self)
            let p1 = raw1.assumingMemoryBound(to: Float.self)
            scratchL.withUnsafeMutableBufferPointer { dstL in
                scratchR.withUnsafeMutableBufferPointer { dstR in
                    memcpy(dstL.baseAddress!, p0, frames * MemoryLayout<Float>.size)
                    memcpy(dstR.baseAddress!, p1, frames * MemoryLayout<Float>.size)
                    onFrames?(dstL.baseAddress!, dstR.baseAddress!, UInt32(frames))
                    _ = vox_ring_write(ringBuffer, dstL.baseAddress!, dstR.baseAddress!, UInt32(frames))
                }
            }
        } else {
            // Interleaved stereo (or mono) Float32
            let ch = max(1, Int(buf0.mNumberChannels))
            frames = min(Int(buf0.mDataByteSize) / (MemoryLayout<Float>.size * ch), scratchL.count)
            let src = raw0.assumingMemoryBound(to: Float.self)
            scratchL.withUnsafeMutableBufferPointer { dstL in
                scratchR.withUnsafeMutableBufferPointer { dstR in
                    if ch == 1 {
                        for i in 0..<frames {
                            let s = src[i]
                            dstL[i] = s
                            dstR[i] = s
                        }
                    } else {
                        for i in 0..<frames {
                            dstL[i] = src[i * ch]
                            dstR[i] = src[i * ch + 1]
                        }
                    }
                    onFrames?(dstL.baseAddress!, dstR.baseAddress!, UInt32(frames))
                    _ = vox_ring_write(ringBuffer, dstL.baseAddress!, dstR.baseAddress!, UInt32(frames))
                }
            }
        }
    }
}
