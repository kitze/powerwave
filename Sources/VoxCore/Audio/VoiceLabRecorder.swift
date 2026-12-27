import Foundation
import Accelerate
import CVoxDSP

public struct WaveformBucket: Codable, Equatable, Sendable {
    public var min: Float
    public var max: Float
    public var rms: Float

    public init(min: Float = 0, max: Float = 0, rms: Float = 0) {
        self.min = min
        self.max = max
        self.rms = rms
    }
}

public enum VoiceLabWaveform {
    public static func buildEnvelope(left: [Float], right: [Float], buckets: Int = 240) -> [WaveformBucket] {
        let total = Swift.min(left.count, right.count)
        guard total > 0, buckets > 0 else { return [] }
        let n = Swift.min(buckets, total)
        var result = [WaveformBucket](repeating: WaveformBucket(), count: n)
        for i in 0..<n {
            let start = (i * total) / n
            let end = Swift.max(start + 1, ((i + 1) * total) / n)
            var minV: Float = 0
            var maxV: Float = 0
            var sumSq: Float = 0
            let count = end - start
            for j in start..<end {
                let s = 0.5 * (left[j] + right[j])
                if s < minV { minV = s }
                if s > maxV { maxV = s }
                sumSq += s * s
            }
            let rms = sqrtf(sumSq / Float(Swift.max(1, count)))
            result[i] = WaveformBucket(min: minV, max: maxV, rms: rms)
        }
        return result
    }

    public static func resampleLinear(_ src: [Float], fromRate: Double, toRate: Double) -> [Float] {
        guard !src.isEmpty, fromRate > 1000, toRate > 1000, abs(fromRate - toRate) > 1.0 else {
            return src
        }
        let ratio = fromRate / toRate
        let outCount = Swift.max(1, Int((Double(src.count) / ratio).rounded()))
        var out = [Float](repeating: 0, count: outCount)
        let last = src.count - 1
        for i in 0..<outCount {
            let pos = Double(i) * ratio
            let idx = Int(pos)
            let frac = Float(pos - Double(idx))
            if idx >= last {
                out[i] = src[last]
            } else {
                out[i] = src[idx] * (1.0 - frac) + src[idx + 1] * frac
            }
        }
        return out
    }
}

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

public struct VoiceLabAuditionResult {
    public let procL: [Float]
    public let procR: [Float]
    public let waveform: [WaveformBucket]
    public let metrics: VoiceLabChannelMetrics
    public let anesApplied: Bool
}

public enum VoiceLabAuditionRenderer {
    public static func renderAudition(
        rawL: [Float],
        rawR: [Float],
        sampleRate: Double,
        dsp: DSPSettingsModel,
        buckets: Int = 240,
        anesApplied: Bool = false
    ) -> VoiceLabAuditionResult {
        let total = Swift.min(rawL.count, rawR.count)
        let sr = sampleRate > 8000 ? sampleRate : 48000.0
        guard total > 0 else {
            let emptyMetrics = VoiceLabAnalyzer.measure(left: [], right: [], sampleRate: sr)
            return VoiceLabAuditionResult(procL: [], procR: [], waveform: [], metrics: emptyMetrics, anesApplied: anesApplied)
        }

        var procL = rawL
        var procR = rawR
        if let engine = vox_dsp_create(sr) {
            defer { vox_dsp_destroy(engine) }
            var cParams = dsp.toCParams()
            vox_dsp_set_params(engine, &cParams)
            let block = 512
            var offset = 0
            while offset < total {
                let n = Swift.min(block, total - offset)
                procL.withUnsafeMutableBufferPointer { lPtr in
                    procR.withUnsafeMutableBufferPointer { rPtr in
                        vox_dsp_process_stereo(
                            engine,
                            lPtr.baseAddress!.advanced(by: offset),
                            rPtr.baseAddress!.advanced(by: offset),
                            UInt32(n)
                        )
                    }
                }
                offset += n
            }
        }

        let waveform = VoiceLabWaveform.buildEnvelope(left: procL, right: procR, buckets: buckets)
        let metrics = VoiceLabAnalyzer.measure(left: procL, right: procR, sampleRate: sr)
        return VoiceLabAuditionResult(
            procL: procL,
            procR: procR,
            waveform: waveform,
            metrics: metrics,
            anesApplied: anesApplied
        )
    }

    /// Runs an isolated offline pass through Apple's AUSoundIsolation if available.
    public static func renderVoiceIsolationPass(
        rawL: [Float],
        rawR: [Float],
        sampleRate: Double,
        strength: Float
    ) async -> (left: [Float], right: [Float])? {
        let total = Swift.min(rawL.count, rawR.count)
        guard total > 0 else { return nil }
        let sr = sampleRate > 8000 ? sampleRate : 48000.0
        let iso = HostedPluginInstance(
            slotID: "audition-ane",
            info: PluginScanner.appleSoundIsolationPlugin(),
            bypassed: false
        )
        let ok = await iso.load(sampleRate: sr, maxFrames: 1024)
        guard ok else { return nil }
        defer { iso.unload() }
        iso.setFirstParameterNormalized(max(0.0, min(1.0, strength)))

        var outL = rawL
        var outR = rawR
        let block = 512
        var offset = 0
        while offset < total {
            let n = Swift.min(block, total - offset)
            outL.withUnsafeMutableBufferPointer { lPtr in
                outR.withUnsafeMutableBufferPointer { rPtr in
                    iso.processStereo(
                        left: lPtr.baseAddress!.advanced(by: offset),
                        right: rPtr.baseAddress!.advanced(by: offset),
                        frames: UInt32(n)
                    )
                }
            }
            offset += n
        }
        return (outL, outR)
    }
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
            verdict = "Input clipping — lower Scarlett Gain 1 (target -12 to -6 dBFS)."
        } else if rStats.peakDb < -26.0 {
            verdict = String(format: "Quiet input (%.1f dBFS) — raise Scarlett Gain 1 or add dbx 286s.", rStats.peakDb)
        } else if rStats.snrDb >= 38.0 {
            verdict = String(format: "Clean SM7B chain · SNR %.0f dB → %.0f dB post-DSP.", rStats.snrDb, pStats.snrDb)
        } else {
            verdict = String(format: "Moderate floor · SNR %.0f dB → %.0f dB post-DSP.", rStats.snrDb, pStats.snrDb)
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

        var meanL: Float = 0, meanR: Float = 0
        vDSP_meanv(left, 1, &meanL, vDSP_Length(n))
        vDSP_meanv(right, 1, &meanR, vDSP_Length(n))
        var acL = [Float](repeating: 0, count: n)
        var acR = [Float](repeating: 0, count: n)
        var negL = -meanL, negR = -meanR
        vDSP_vsadd(left, 1, &negL, &acL, 1, vDSP_Length(n))
        vDSP_vsadd(right, 1, &negR, &acR, 1, vDSP_Length(n))

        var peakL: Float = 0, peakR: Float = 0
        vDSP_maxmgv(acL, 1, &peakL, vDSP_Length(n))
        vDSP_maxmgv(acR, 1, &peakR, vDSP_Length(n))
        let peakLin = max(peakL, peakR)

        var rmsL: Float = 0, rmsR: Float = 0
        vDSP_rmsqv(acL, 1, &rmsL, vDSP_Length(n))
        vDSP_rmsqv(acR, 1, &rmsR, vDSP_Length(n))
        let rmsLin = sqrtf(0.5 * (rmsL * rmsL + rmsR * rmsR))

        let truePeakLin = max(peakLin, max(estimateTruePeak(acL), estimateTruePeak(acR)))
        let (intLufs, maxMomLufs) = computeBS1770LUFS(left: acL, right: acR, sampleRate: sr)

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
            power[i] = yl * yl + yr * yr
        }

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
/// with zero-alloc live waveforms, sample-accurate A/B switching, looping/scrubbing,
/// and a dedicated real-time `CVoxDSP` live preset re-audition engine.
public struct VoiceLabAuditionMeters: Equatable {
    public var peakDb: Float = -96
    public var lufs: Float = -70
    public var gateGR: Float = 0
    public var deesserGR: Float = 0
    public var compGR: Float = 0
    public var limiterGR: Float = 0

    public init(
        peakDb: Float = -96,
        lufs: Float = -70,
        gateGR: Float = 0,
        deesserGR: Float = 0,
        compGR: Float = 0,
        limiterGR: Float = 0
    ) {
        self.peakDb = peakDb
        self.lufs = lufs
        self.gateGR = gateGR
        self.deesserGR = deesserGR
        self.compGR = compGR
        self.limiterGR = limiterGR
    }
}

public final class VoiceLabRecorder {
    public enum PlaybackSlot: String, CaseIterable, Identifiable {
        case takeARaw
        case takeAProcessed
        case takeBRaw
        case takeBProcessed
        case takeAAudition

        public var id: String { rawValue }
    }

    public static let liveBucketCount = 240
    private let maxSamples: Int = 96000 * 15 // up to 15s @ 96 kHz
    private let lock = NSLock()

    // Active recording buffers
    private var captureSampleRate: Double = 48000
    private var targetFrames: Int = 48000 * 5
    private var recRawL: [Float] = []
    private var recRawR: [Float] = []
    private var recProcL: [Float] = []
    private var recProcR: [Float] = []
    private var liveRawBuckets: [WaveformBucket] = Array(repeating: WaveformBucket(), count: VoiceLabRecorder.liveBucketCount)
    private var liveProcBuckets: [WaveformBucket] = Array(repeating: WaveformBucket(), count: VoiceLabRecorder.liveBucketCount)
    private var recording: Bool = false

    // Loaded playback buffers (Take A and optional Take B)
    private var takeARawL: [Float] = [], takeARawR: [Float] = []
    private var takeAProcL: [Float] = [], takeAProcR: [Float] = []
    private var takeAAnneRawL: [Float]? = nil, takeAAnneRawR: [Float]? = nil
    private var takeBRawL: [Float] = [], takeBRawR: [Float] = []
    private var takeBProcL: [Float] = [], takeBProcR: [Float] = []
    private var playbackSampleRate: Double = 48000

    // Independent live audition DSP engine + pre-allocated scratch buffers (RT safe)
    private var auditionDsp: OpaquePointer? = nil
    private var auditionTmpL: [Float] = [Float](repeating: 0, count: 4096)
    private var auditionTmpR: [Float] = [Float](repeating: 0, count: 4096)
    private var crossfadeSamplesRemaining: Int = 0
    private var crossfadeTotalSamples: Int = 960 // 20 ms @ 48 kHz

    // Playback transport state
    private var playing: Bool = false
    private var activeSlot: PlaybackSlot = .takeAProcessed
    private var playCursor: Int = 0
    private var loopOn: Bool = false
    private var loopStartFrac: Double = 0.0
    private var loopEndFrac: Double = 1.0

    public var isRecording: Bool { lock.withLock { recording } }
    public var isPlaying: Bool { lock.withLock { playing } }
    public var currentPlaybackSlot: PlaybackSlot { lock.withLock { activeSlot } }
    public var hasTakeA: Bool { lock.withLock { !takeARawL.isEmpty && !takeAProcL.isEmpty } }
    public var hasTakeB: Bool { lock.withLock { !takeBRawL.isEmpty && !takeBProcL.isEmpty } }

    public var loopEnabled: Bool {
        get { lock.withLock { loopOn } }
        set { lock.withLock { loopOn = newValue } }
    }

    public var recordProgress: Double {
        lock.withLock {
            guard targetFrames > 0 else { return 0 }
            return min(1.0, Double(recRawL.count) / Double(targetFrames))
        }
    }

    public var recordElapsedSeconds: Double {
        lock.withLock {
            Double(recRawL.count) / max(1.0, captureSampleRate)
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

    deinit {
        if let dsp = auditionDsp {
            vox_dsp_destroy(dsp)
            auditionDsp = nil
        }
    }

    public func prepareAuditionEngine(sampleRate: Double, dsp: DSPSettingsModel) {
        let sr = sampleRate > 8000 ? sampleRate : 48000.0
        var cParams = dsp.toCParams()
        lock.withLock {
            playbackSampleRate = sr
            crossfadeTotalSamples = max(64, Int((sr * 0.020).rounded()))
            if let existing = auditionDsp {
                vox_dsp_reset(existing, sr)
            } else {
                auditionDsp = vox_dsp_create(sr)
            }
            if let active = auditionDsp {
                vox_dsp_set_params(active, &cParams)
            }
        }
    }

    public func updateAuditionDSP(_ dsp: DSPSettingsModel, crossfade: Bool = false) {
        var cParams = dsp.toCParams()
        lock.withLock {
            if auditionDsp == nil {
                auditionDsp = vox_dsp_create(playbackSampleRate)
            }
            if let active = auditionDsp {
                vox_dsp_set_params(active, &cParams)
            }
            if crossfade {
                crossfadeSamplesRemaining = crossfadeTotalSamples
            }
        }
    }

    public func setAuditionIsolatedRaw(left: [Float]?, right: [Float]?) {
        lock.withLock {
            if let l = left, let r = right, l.count == r.count, !l.isEmpty {
                takeAAnneRawL = l
                takeAAnneRawR = r
            } else {
                takeAAnneRawL = nil
                takeAAnneRawR = nil
            }
        }
    }

    public func auditionLiveMeters() -> VoiceLabAuditionMeters {
        lock.withLock {
            guard let dsp = auditionDsp else { return VoiceLabAuditionMeters() }
            var snap = VoxMeterSnapshot()
            vox_dsp_read_meters(dsp, &snap)
            return VoiceLabAuditionMeters(
                peakDb: max(snap.output_peak_l_db, snap.output_peak_r_db),
                lufs: snap.momentary_lufs,
                gateGR: snap.gate_gr_db,
                deesserGR: snap.deesser_gr_db,
                compGR: snap.comp_gr_db,
                limiterGR: snap.limiter_gr_db
            )
        }
    }

    public func setLoopRange(start: Double, end: Double) {
        let s = max(0.0, min(0.99, start))
        let e = max(s + 0.01, min(1.0, end))
        lock.withLock {
            loopStartFrac = s
            loopEndFrac = e
        }
    }

    public func seek(toFraction fraction: Double) {
        let clamped = max(0.0, min(0.9999, fraction))
        lock.withLock {
            let (l, _) = activeBuffersLocked()
            guard !l.isEmpty else { playCursor = 0; return }
            playCursor = min(l.count - 1, Int((clamped * Double(l.count)).rounded()))
        }
    }

    public func liveRecordingWaveforms() -> (raw: [WaveformBucket], proc: [WaveformBucket], count: Int) {
        lock.withLock {
            (liveRawBuckets, liveProcBuckets, recRawL.count)
        }
    }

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
            for i in 0..<Self.liveBucketCount {
                liveRawBuckets[i] = WaveformBucket()
                liveProcBuckets[i] = WaveformBucket()
            }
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

    /// Called from hardware input thread — `lock.try()` guarantees zero blocking and zero allocs.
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
        let startCount = recRawL.count
        let remain = targetFrames - startCount
        let n = min(frames, remain)
        if n > 0 {
            recRawL.append(contentsOf: UnsafeBufferPointer(start: rawL, count: n))
            recRawR.append(contentsOf: UnsafeBufferPointer(start: rawR, count: n))
            recProcL.append(contentsOf: UnsafeBufferPointer(start: procL, count: n))
            recProcR.append(contentsOf: UnsafeBufferPointer(start: procR, count: n))

            let buckets = Self.liveBucketCount
            let total = max(1, targetFrames)
            for i in 0..<n {
                let bIdx = min(buckets - 1, ((startCount + i) * buckets) / total)
                let rs = 0.5 * (rawL[i] + rawR[i])
                if rs < liveRawBuckets[bIdx].min { liveRawBuckets[bIdx].min = rs }
                if rs > liveRawBuckets[bIdx].max { liveRawBuckets[bIdx].max = rs }
                let ra = abs(rs)
                if ra > liveRawBuckets[bIdx].rms { liveRawBuckets[bIdx].rms = ra * 0.7 }

                let ps = 0.5 * (procL[i] + procR[i])
                if ps < liveProcBuckets[bIdx].min { liveProcBuckets[bIdx].min = ps }
                if ps > liveProcBuckets[bIdx].max { liveProcBuckets[bIdx].max = ps }
                let pa = abs(ps)
                if pa > liveProcBuckets[bIdx].rms { liveProcBuckets[bIdx].rms = pa * 0.7 }
            }
        }
        if recRawL.count >= targetFrames {
            recording = false
        }
    }

    public func loadPlaybackTakeA(
        rawL: [Float],
        rawR: [Float],
        procL: [Float],
        procR: [Float],
        sourceSampleRate: Double? = nil,
        playbackSampleRate targetRate: Double? = nil
    ) {
        let outRL: [Float]
        let outRR: [Float]
        let outPL: [Float]
        let outPR: [Float]
        if let srcSR = sourceSampleRate, let dstSR = targetRate, abs(srcSR - dstSR) > 1.0 {
            outRL = VoiceLabWaveform.resampleLinear(rawL, fromRate: srcSR, toRate: dstSR)
            outRR = VoiceLabWaveform.resampleLinear(rawR, fromRate: srcSR, toRate: dstSR)
            outPL = VoiceLabWaveform.resampleLinear(procL, fromRate: srcSR, toRate: dstSR)
            outPR = VoiceLabWaveform.resampleLinear(procR, fromRate: srcSR, toRate: dstSR)
        } else {
            outRL = rawL; outRR = rawR; outPL = procL; outPR = procR
        }

        lock.withLock {
            if let dstSR = targetRate, dstSR > 8000 { playbackSampleRate = dstSR }
            takeARawL = outRL
            takeARawR = outRR
            takeAProcL = outPL
            takeAProcR = outPR
            takeAAnneRawL = nil
            takeAAnneRawR = nil
            let len = min(outRL.count, outPL.count)
            if playCursor >= len { playCursor = 0 }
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
            if slot == .takeAAudition && auditionDsp == nil {
                auditionDsp = vox_dsp_create(playbackSampleRate)
            }
            let loopStartIdx = min(max(0, l.count - 1), Int(Double(l.count) * loopStartFrac))
            if playCursor < loopStartIdx || playCursor >= l.count {
                playCursor = loopStartIdx
            }
            playing = true
        }
    }

    /// Flips seamlessly between Raw / Processed / Audition / Take B at the exact sample cursor.
    public func switchPlaybackSlot(_ slot: PlaybackSlot) {
        lock.withLock {
            activeSlot = slot
            let (l, _) = activeBuffersLocked()
            guard !l.isEmpty else {
                playing = false
                return
            }
            if slot == .takeAAudition {
                crossfadeSamplesRemaining = crossfadeTotalSamples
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

    /// Mixes stereo A/B or live `CVoxDSP` Audition playback into the Monitor bus with zero allocs.
    public func mixPlayback(
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>,
        frames: Int,
        gain: Float = 1.0
    ) {
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard playing, frames > 0 else { return }

        let (srcL, srcR) = activeBuffersLocked()
        let total = min(srcL.count, srcR.count)
        guard total > 0 else {
            playing = false
            playCursor = 0
            return
        }

        let startBound = max(0, min(total - 1, Int(Double(total) * loopStartFrac)))
        let endBound = max(startBound + 1, min(total, Int(Double(total) * loopEndFrac)))
        if playCursor < startBound || playCursor >= endBound {
            playCursor = startBound
        }

        let isAudition = (activeSlot == .takeAAudition)
        var outOffset = 0
        while outOffset < frames {
            let chunkMax = min(frames - outOffset, auditionTmpL.count)
            let avail = endBound - playCursor
            if avail <= 0 {
                if loopOn {
                    playCursor = startBound
                    continue
                } else {
                    playing = false
                    playCursor = 0
                    break
                }
            }
            let n = min(chunkMax, avail)

            if isAudition, let dsp = auditionDsp {
                for i in 0..<n {
                    auditionTmpL[i] = srcL[playCursor + i]
                    auditionTmpR[i] = srcR[playCursor + i]
                }
                auditionTmpL.withUnsafeMutableBufferPointer { lPtr in
                    auditionTmpR.withUnsafeMutableBufferPointer { rPtr in
                        vox_dsp_process_stereo(dsp, lPtr.baseAddress!, rPtr.baseAddress!, UInt32(n))
                    }
                }
                if gain > 0.0001 {
                    for i in 0..<n {
                        var xf: Float = 1.0
                        if crossfadeSamplesRemaining > 0 {
                            let done = crossfadeTotalSamples - crossfadeSamplesRemaining
                            xf = min(1.0, Float(done) / Float(max(1, crossfadeTotalSamples)))
                            crossfadeSamplesRemaining -= 1
                        }
                        let g = gain * xf
                        left[outOffset + i] += auditionTmpL[i] * g
                        right[outOffset + i] += auditionTmpR[i] * g
                    }
                }
            } else if gain > 0.0001 {
                for i in 0..<n {
                    left[outOffset + i] += srcL[playCursor + i] * gain
                    right[outOffset + i] += srcR[playCursor + i] * gain
                }
            }

            playCursor += n
            outOffset += n
            if playCursor >= endBound {
                if loopOn {
                    playCursor = startBound
                } else {
                    playing = false
                    playCursor = 0
                    break
                }
            }
        }
    }

    private func activeBuffersLocked() -> ([Float], [Float]) {
        switch activeSlot {
        case .takeARaw:
            return (takeARawL, takeARawR)
        case .takeAProcessed:
            return (takeAProcL, takeAProcR)
        case .takeAAudition:
            if let aL = takeAAnneRawL, let aR = takeAAnneRawR {
                return (aL, aR)
            }
            return (takeARawL, takeARawR)
        case .takeBRaw:
            return (takeBRawL, takeBRawR)
        case .takeBProcessed:
            return (takeBProcL, takeBProcR)
        }
    }
}
