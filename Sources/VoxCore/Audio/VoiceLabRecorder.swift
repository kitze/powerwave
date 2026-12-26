import Foundation
import Accelerate

public struct VoiceLabCapturedAudio {
    public let rawL: [Float]
    public let rawR: [Float]
    public let procL: [Float]
    public let procR: [Float]
    public let sampleRate: Double
    public let metrics: VoiceLabMetricsSnapshot

    public var frameCount: Int { rawL.count }
    public var durationSeconds: Double { Double(rawL.count) / max(1.0, sampleRate) }
}

/// Pure, testable acoustic analyzer computing Peak, True Peak (4x oversampled dBTP),
/// RMS, ITU-R BS.1770-4 K-weighted Integrated & max Momentary LUFS, noise floor, SNR,
/// and sub-70 Hz rumble % for both raw and processed stereo buffers.
public enum VoiceLabAnalyzer {
    public static func analyze(
        rawL: [Float],
        rawR: [Float],
        procL: [Float],
        procR: [Float],
        sampleRate: Double
    ) -> VoiceLabMetricsSnapshot {
        let rStats = measure(left: rawL, right: rawR, sampleRate: sampleRate)
        let pStats = measure(left: procL, right: procR, sampleRate: sampleRate)

        let verdict: String
        if rStats.peakDb > -2.0 {
            verdict = "Input clipping — dial Scarlett Gain 1 down slightly (aim for -12 to -6 dBFS peaks)."
        } else if rStats.peakDb < -26.0 {
            verdict = String(format: "Signal quiet (peak %.1f dBFS) — turn Scarlett Gain 1 up, or wire your dbx 286s → Rear Input 3.", rStats.peakDb)
        } else if rStats.snrDb >= 38.0 {
            verdict = String(format: "Clean straight-in SM7B! SNR %.0f dB → %.0f dB post-DSP (no dbx needed unless you want analog color).", rStats.snrDb, pStats.snrDb)
        } else {
            verdict = String(format: "Moderate floor (SNR %.0f dB) — VoxCore HPF+Gate cleaned it to %.0f dB; dbx 286s → Rear Input 3 will boost raw headroom further.", rStats.snrDb, pStats.snrDb)
        }

        return VoiceLabMetricsSnapshot(raw: rStats, processed: pStats, hardwareVerdict: verdict)
    }

    public static func measure(left: [Float], right: [Float], sampleRate: Double) -> VoiceLabChannelMetrics {
        let n = min(left.count, right.count)
        guard n > 0 else {
            return VoiceLabChannelMetrics(
                peakDb: -120, truePeakDbTP: -120, rmsDb: -120,
                integratedLufs: -70, momentaryLufsMax: -70,
                noiseFloorDb: -90, snrDb: 0, sub70HzPct: 0
            )
        }
        let sr = sampleRate > 8000 ? sampleRate : 48000.0
        func toDb(_ v: Float) -> Float { v > 1e-7 ? 20.0 * log10f(v) : -120.0 }

        // Remove DC offset per channel
        var meanL: Float = 0, meanR: Float = 0
        vDSP_meanv(left, 1, &meanL, vDSP_Length(n))
        vDSP_meanv(right, 1, &meanR, vDSP_Length(n))
        var acL = [Float](repeating: 0, count: n)
        var acR = [Float](repeating: 0, count: n)
        var negL = -meanL, negR = -meanR
        vDSP_vsadd(left, 1, &negL, &acL, 1, vDSP_Length(n))
        vDSP_vsadd(right, 1, &negR, &acR, 1, vDSP_Length(n))

        // Sample peak & RMS across L/R
        var peakL: Float = 0, peakR: Float = 0
        vDSP_maxmgv(acL, 1, &peakL, vDSP_Length(n))
        vDSP_maxmgv(acR, 1, &peakR, vDSP_Length(n))
        let peakLin = max(peakL, peakR)

        var rmsL: Float = 0, rmsR: Float = 0
        vDSP_rmsqv(acL, 1, &rmsL, vDSP_Length(n))
        vDSP_rmsqv(acR, 1, &rmsR, vDSP_Length(n))
        let rmsLin = sqrtf(0.5 * (rmsL * rmsL + rmsR * rmsR))

        // 4x oversampled True Peak (Catmull-Rom cubic interpolation across L and R)
        let truePeakLin = max(peakLin, max(estimateTruePeak(acL), estimateTruePeak(acR)))

        // ITU-R BS.1770-4 K-weighted Integrated & max Momentary LUFS
        let (intLufs, maxMomLufs) = computeBS1770LUFS(left: acL, right: acR, sampleRate: sr)

        // Mono sum for 100ms noise floor / SNR + sub-70 Hz rumble FFT
        var mono = [Float](repeating: 0, count: n)
        var half: Float = 0.5
        vDSP_vadd(acL, 1, acR, 1, &mono, 1, vDSP_Length(n))
        vDSP_vsmul(mono, 1, &half, &mono, 1, vDSP_Length(n))

        let chunk = max(256, Int((sr * 0.1).rounded()))
        var chunkDb: [Float] = []
        var offset = 0
        while offset + chunk <= n {
            var cRms: Float = 0
            mono.withUnsafeBufferPointer { ptr in
                vDSP_rmsqv(ptr.baseAddress!.advanced(by: offset), 1, &cRms, vDSP_Length(chunk))
            }
            chunkDb.append(toDb(cRms))
            offset += chunk
        }
        chunkDb.sort()
        let floorDb = chunkDb.isEmpty ? -90 : chunkDb[min(chunkDb.count - 1, max(0, chunkDb.count / 10))]
        let activeDb = chunkDb.isEmpty ? toDb(rmsLin) : chunkDb[min(chunkDb.count - 1, (chunkDb.count * 85) / 100)]
        let snrDb = max(0, activeDb - floorDb)

        let sub70Pct = computeSub70Percent(mono: mono, sampleRate: sr)

        return VoiceLabChannelMetrics(
            peakDb: toDb(peakLin),
            truePeakDbTP: toDb(truePeakLin),
            rmsDb: toDb(rmsLin),
            integratedLufs: intLufs,
            momentaryLufsMax: maxMomLufs,
            noiseFloorDb: floorDb,
            snrDb: snrDb,
            sub70HzPct: sub70Pct
        )
    }

    private static func estimateTruePeak(_ x: [Float]) -> Float {
        guard x.count >= 4 else { return 0 }
        var maxVal: Float = 0
        for i in 1..<(x.count - 2) {
            let p0 = x[i - 1], p1 = x[i], p2 = x[i + 1], p3 = x[i + 2]
            maxVal = max(maxVal, abs(p1))
            // Evaluate at t = 0.25, 0.5, 0.75 (4x oversampling)
            for t in [Float(0.25), Float(0.5), Float(0.75)] {
                let t2 = t * t
                let t3 = t2 * t
                let y = 0.5 * ((2.0 * p1)
                    + (-p0 + p2) * t
                    + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
                    + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)
                maxVal = max(maxVal, abs(y))
            }
        }
        return maxVal
    }

    private struct Biquad {
        let b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
        var z1: Double = 0
        var z2: Double = 0

        mutating func process(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }

        static func kShelf(sampleRate: Double) -> Biquad {
            let f0 = 1681.974450955533
            let gainDb = 3.999843853973347
            let Q = 0.7071752369554196
            let K = tan(Double.pi * f0 / sampleRate)
            let Vh = pow(10.0, gainDb / 20.0)
            let Vb = pow(Vh, 0.4996667741545416)
            let a0 = 1.0 + K / Q + K * K
            return Biquad(
                b0: (Vh + Vb * K / Q + K * K) / a0,
                b1: (2.0 * (K * K - Vh)) / a0,
                b2: (Vh - Vb * K / Q + K * K) / a0,
                a1: (2.0 * (K * K - 1.0)) / a0,
                a2: (1.0 - K / Q + K * K) / a0
            )
        }

        static func kHPF(sampleRate: Double) -> Biquad {
            let f0 = 38.13547087602444
            let Q = 0.5003270373238773
            let K = tan(Double.pi * f0 / sampleRate)
            let a0 = 1.0 + K / Q + K * K
            return Biquad(
                b0: 1.0 / a0,
                b1: -2.0 / a0,
                b2: 1.0 / a0,
                a1: (2.0 * (K * K - 1.0)) / a0,
                a2: (1.0 - K / Q + K * K) / a0
            )
        }
    }

    private static func computeBS1770LUFS(left: [Float], right: [Float], sampleRate: Double) -> (integrated: Float, maxMomentary: Float) {
        let n = min(left.count, right.count)
        guard n > 0 else { return (-70, -70) }

        var sL = Biquad.kShelf(sampleRate: sampleRate)
        var hL = Biquad.kHPF(sampleRate: sampleRate)
        var sR = Biquad.kShelf(sampleRate: sampleRate)
        var hR = Biquad.kHPF(sampleRate: sampleRate)

        var power = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let yl = hL.process(sL.process(Double(left[i])))
            let yr = hR.process(sR.process(Double(right[i])))
            // Stereo BS.1770 weighting: 1.0*L^2 + 1.0*R^2
            power[i] = yl * yl + yr * yr
        }

        // Prefix sums for fast O(N) 400ms block power with 100ms hop
        var prefix = [Double](repeating: 0, count: n + 1)
        for i in 0..<n { prefix[i + 1] = prefix[i] + power[i] }

        let blockLen = max(1, Int((sampleRate * 0.400).rounded()))
        let hopLen = max(1, Int((sampleRate * 0.100).rounded()))

        func toLufs(_ meanP: Double) -> Float {
            guard meanP > 1e-12 else { return -70.0 }
            return Float(max(-70.0, -0.691 + 10.0 * log10(meanP)))
        }

        if n < blockLen {
            let meanP = prefix[n] / Double(n)
            let v = toLufs(meanP)
            return (v, v)
        }

        var blockPowers: [Double] = []
        var maxMomentary: Float = -70.0
        var start = 0
        while start + blockLen <= n {
            let mp = (prefix[start + blockLen] - prefix[start]) / Double(blockLen)
            blockPowers.append(mp)
            let l = toLufs(mp)
            if l > maxMomentary { maxMomentary = l }
            start += hopLen
        }

        // BS.1770-4 double-gating: -70 LUFS absolute gate, then -10 LU relative gate
        let absThreshold = pow(10.0, (-70.0 + 0.691) / 10.0)
        let absGated = blockPowers.filter { $0 > absThreshold }
        guard !absGated.isEmpty else { return (-70.0, maxMomentary) }

        let ungatedMean = absGated.reduce(0, +) / Double(absGated.count)
        let relThreshold = ungatedMean * pow(10.0, -10.0 / 10.0)
        let relGated = absGated.filter { $0 > relThreshold }
        let finalMean = relGated.isEmpty ? ungatedMean : (relGated.reduce(0, +) / Double(relGated.count))
        return (toLufs(finalMean), maxMomentary)
    }

    private static func computeSub70Percent(mono: [Float], sampleRate: Double) -> Float {
        let nFFT = 4096
        guard mono.count >= nFFT, let setup = vDSP_create_fftsetup(12, FFTRadix(kFFTRadix2)) else {
            return 0
        }
        defer { vDSP_destroy_fftsetup(setup) }
        let start = (mono.count - nFFT) / 2
        var win = [Float](repeating: 0, count: nFFT)
        vDSP_hann_window(&win, vDSP_Length(nFFT), Int32(vDSP_HANN_NORM))
        var seg = [Float](repeating: 0, count: nFFT)
        for i in 0..<nFFT { seg[i] = mono[start + i] * win[i] }
        var real = [Float](repeating: 0, count: nFFT / 2)
        var imag = [Float](repeating: 0, count: nFFT / 2)
        real.withUnsafeMutableBufferPointer { rPtr in
            imag.withUnsafeMutableBufferPointer { iPtr in
                var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                seg.withUnsafeBytes { raw in
                    let cPtr = raw.bindMemory(to: DSPComplex.self).baseAddress!
                    vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(nFFT / 2))
                }
                vDSP_fft_zrip(setup, &split, 1, 12, FFTDirection(FFT_FORWARD))
            }
        }
        let binHz = Float(sampleRate) / Float(nFFT)
        var totalP: Float = 0
        var subP: Float = 0
        for k in 1..<(nFFT / 2) {
            let p = real[k] * real[k] + imag[k] * imag[k]
            totalP += p
            if Float(k) * binHz < 70.0 { subP += p }
        }
        return totalP > 1e-12 ? (subP / totalP) * 100.0 : 0
    }
}

/// Captures synchronized stereo Raw (pre-DSP) and Processed (post-DSP/FX) audio
/// and drives sample-accurate live A/B (and Take A vs Take B) playback on the Monitor bus.
public final class VoiceLabRecorder {
    public enum PlaybackSlot: String, CaseIterable, Identifiable {
        case takeARaw
        case takeAProcessed
        case takeBRaw
        case takeBProcessed

        public var id: String { rawValue }
    }

    private let maxSamples: Int = 48000 * 15 // up to 15 seconds @ 48 kHz
    private let lock = NSLock()

    // Active recording buffers
    private var captureSampleRate: Double = 48000
    private var targetFrames: Int = 48000 * 5
    private var recRawL: [Float] = []
    private var recRawR: [Float] = []
    private var recProcL: [Float] = []
    private var recProcR: [Float] = []
    private var recording: Bool = false

    // Loaded playback buffers (Take A and optional Take B)
    private var takeARawL: [Float] = [], takeARawR: [Float] = []
    private var takeAProcL: [Float] = [], takeAProcR: [Float] = []
    private var takeBRawL: [Float] = [], takeBRawR: [Float] = []
    private var takeBProcL: [Float] = [], takeBProcR: [Float] = []

    // Playback state
    private var playing: Bool = false
    private var activeSlot: PlaybackSlot = .takeAProcessed
    private var playCursor: Int = 0

    public var isRecording: Bool { lock.withLock { recording } }
    public var isPlaying: Bool { lock.withLock { playing } }
    public var currentPlaybackSlot: PlaybackSlot { lock.withLock { activeSlot } }
    public var hasTakeA: Bool { lock.withLock { !takeARawL.isEmpty && !takeAProcL.isEmpty } }
    public var hasTakeB: Bool { lock.withLock { !takeBRawL.isEmpty && !takeBProcL.isEmpty } }

    public var recordProgress: Double {
        lock.withLock {
            guard targetFrames > 0 else { return 0 }
            return min(1.0, Double(recRawL.count) / Double(targetFrames))
        }
    }

    public var playbackProgress: Double {
        lock.withLock {
            let (l, _) = activeBuffersLocked()
            guard !l.isEmpty else { return 0 }
            return min(1.0, Double(playCursor) / Double(l.count))
        }
    }

    public init() {}

    public func startRecording(durationSeconds: Double = 5.0, sampleRate: Double = 48000) {
        let sr = sampleRate > 8000 ? sampleRate : 48000
        let clampedDur = max(1.0, min(15.0, durationSeconds))
        let target = min(maxSamples, Int((sr * clampedDur).rounded()))
        lock.withLock {
            captureSampleRate = sr
            targetFrames = target
            recRawL.removeAll(keepingCapacity: true)
            recRawR.removeAll(keepingCapacity: true)
            recProcL.removeAll(keepingCapacity: true)
            recProcR.removeAll(keepingCapacity: true)
            recRawL.reserveCapacity(target)
            recRawR.reserveCapacity(target)
            recProcL.reserveCapacity(target)
            recProcR.reserveCapacity(target)
            playing = false
            recording = true
        }
    }

    public func stopRecording() -> VoiceLabCapturedAudio? {
        let captured: ([Float], [Float], [Float], [Float], Double) = lock.withLock {
            recording = false
            return (recRawL, recRawR, recProcL, recProcR, captureSampleRate)
        }
        let (rL, rR, pL, pR, sr) = captured
        let minFrames = Int(sr * 0.1)
        guard rL.count >= minFrames, rL.count == pL.count else { return nil }
        let metrics = VoiceLabAnalyzer.analyze(rawL: rL, rawR: rR, procL: pL, procR: pR, sampleRate: sr)
        return VoiceLabCapturedAudio(rawL: rL, rawR: rR, procL: pL, procR: pR, sampleRate: sr, metrics: metrics)
    }

    /// Called from hardware input thread — lock.try() guarantees zero blocking on RT audio.
    public func ingestAudio(
        rawL: UnsafePointer<Float>,
        rawR: UnsafePointer<Float>,
        procL: UnsafePointer<Float>,
        procR: UnsafePointer<Float>,
        frames: Int,
        sampleRate: Double = 48000
    ) {
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard recording else { return }
        if recRawL.isEmpty && sampleRate > 8000 {
            captureSampleRate = sampleRate
        }
        let remain = targetFrames - recRawL.count
        let n = min(frames, remain)
        if n > 0 {
            recRawL.append(contentsOf: UnsafeBufferPointer(start: rawL, count: n))
            recRawR.append(contentsOf: UnsafeBufferPointer(start: rawR, count: n))
            recProcL.append(contentsOf: UnsafeBufferPointer(start: procL, count: n))
            recProcR.append(contentsOf: UnsafeBufferPointer(start: procR, count: n))
        }
        if recRawL.count >= targetFrames {
            recording = false
        }
    }

    public func loadPlaybackTakeA(rawL: [Float], rawR: [Float], procL: [Float], procR: [Float]) {
        lock.withLock {
            takeARawL = rawL
            takeARawR = rawR
            takeAProcL = procL
            takeAProcR = procR
            if activeSlot == .takeARaw || activeSlot == .takeAProcessed {
                let len = min(rawL.count, procL.count)
                if playCursor >= len { playCursor = 0 }
            }
        }
    }

    public func loadPlaybackTakeB(rawL: [Float], rawR: [Float], procL: [Float], procR: [Float]) {
        lock.withLock {
            takeBRawL = rawL
            takeBRawR = rawR
            takeBProcL = procL
            takeBProcR = procR
            if activeSlot == .takeBRaw || activeSlot == .takeBProcessed {
                let len = min(rawL.count, procL.count)
                if playCursor >= len { playCursor = 0 }
            }
        }
    }

    public func clearPlaybackTakeB() {
        lock.withLock {
            takeBRawL.removeAll()
            takeBRawR.removeAll()
            takeBProcL.removeAll()
            takeBProcR.removeAll()
            if activeSlot == .takeBRaw || activeSlot == .takeBProcessed {
                playing = false
                activeSlot = .takeAProcessed
                playCursor = 0
            }
        }
    }

    public func startPlayback(slot: PlaybackSlot) {
        lock.withLock {
            activeSlot = slot
            let (l, _) = activeBuffersLocked()
            guard !l.isEmpty else {
                playing = false
                return
            }
            playCursor = 0
            playing = true
        }
    }

    /// Flips seamlessly between Raw/Processed or Take A/Take B at the exact current sample cursor.
    public func switchPlaybackSlot(_ slot: PlaybackSlot) {
        lock.withLock {
            activeSlot = slot
            let (l, _) = activeBuffersLocked()
            guard !l.isEmpty else {
                playing = false
                return
            }
            if playCursor >= l.count {
                playCursor = max(0, l.count - 1)
            }
        }
    }

    public func stopPlayback() {
        lock.withLock {
            playing = false
            playCursor = 0
        }
    }

    /// Mixes stereo A/B playback cleanly into Monitor bus without blocking or allocating.
    public func mixPlayback(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard playing else { return }
        let (srcL, srcR) = activeBuffersLocked()
        let total = min(srcL.count, srcR.count)
        let avail = total - playCursor
        if avail <= 0 {
            playing = false
            playCursor = 0
            return
        }
        let n = min(frames, avail)
        for i in 0..<n {
            left[i] += srcL[playCursor + i]
            right[i] += srcR[playCursor + i]
        }
        playCursor += n
        if playCursor >= total {
            playing = false
            playCursor = 0
        }
    }

    private func activeBuffersLocked() -> ([Float], [Float]) {
        switch activeSlot {
        case .takeARaw:       return (takeARawL, takeARawR)
        case .takeAProcessed: return (takeAProcL, takeAProcR)
        case .takeBRaw:       return (takeBRawL, takeBRawR)
        case .takeBProcessed: return (takeBProcL, takeBProcR)
        }
    }
}
