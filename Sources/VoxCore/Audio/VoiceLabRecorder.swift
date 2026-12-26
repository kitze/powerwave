import Foundation
import Accelerate

public struct VoiceAnalysisReport: Equatable {
    public let durationSeconds: Double
    public let rawPeakDb: Float
    public let rawRmsDb: Float
    public let rawNoiseFloorDb: Float
    public let rawSnrDb: Float
    public let rawSub70Pct: Float

    public let procPeakDb: Float
    public let procRmsDb: Float
    public let procNoiseFloorDb: Float
    public let procSnrDb: Float
    public let procSub70Pct: Float

    public let hardwareVerdict: String
}

/// Captures synchronized Raw (pre-DSP) and Processed (post-DSP/FX) audio for instant A/B
/// comparison and real-time SM7B acoustic diagnostics (SNR, noise floor, sub-70Hz rumble, dbx verdict).
public final class VoiceLabRecorder {
    private let sampleRate: Double = 48000
    private let maxSamples: Int = 48000 * 6 // up to 6 seconds
    private let lock = NSLock()

    private var rawSamples: [Float] = []
    private var procSamples: [Float] = []
    private var recording: Bool = false

    // Playback state
    private var playing: Bool = false
    private var playProcessed: Bool = true
    private var playCursor: Int = 0

    public var isRecording: Bool { lock.withLock { recording } }
    public var isPlaying: Bool { lock.withLock { playing } }
    public var isPlayingProcessed: Bool { lock.withLock { playProcessed } }
    public var hasTake: Bool { lock.withLock { !rawSamples.isEmpty && !procSamples.isEmpty } }

    public var recordProgress: Double {
        lock.withLock { min(1.0, Double(rawSamples.count) / Double(48000 * 5)) }
    }

    public func startRecording() {
        lock.withLock {
            rawSamples.removeAll(keepingCapacity: true)
            procSamples.removeAll(keepingCapacity: true)
            rawSamples.reserveCapacity(maxSamples)
            procSamples.reserveCapacity(maxSamples)
            playing = false
            recording = true
        }
    }

    public func stopRecording() -> VoiceAnalysisReport? {
        let (raw, proc): ([Float], [Float]) = lock.withLock {
            recording = false
            return (rawSamples, procSamples)
        }
        guard raw.count > 4800, proc.count > 4800 else { return nil }
        return analyze(raw: raw, proc: proc)
    }

    /// Called from hardware input thread — only copies when recording is active
    public func ingestAudio(rawL: UnsafePointer<Float>, procL: UnsafePointer<Float>, frames: Int) {
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard recording else { return }
        let remain = maxSamples - rawSamples.count
        let n = min(frames, remain)
        if n > 0 {
            rawSamples.append(contentsOf: UnsafeBufferPointer(start: rawL, count: n))
            procSamples.append(contentsOf: UnsafeBufferPointer(start: procL, count: n))
        }
        if rawSamples.count >= 48000 * 5 {
            recording = false
        }
    }

    public func startPlayback(processed: Bool) {
        lock.withLock {
            guard !rawSamples.isEmpty else { return }
            playProcessed = processed
            playCursor = 0
            playing = true
        }
    }

    public func switchPlaybackMode(processed: Bool) {
        lock.withLock { playProcessed = processed }
    }

    public func stopPlayback() {
        lock.withLock { playing = false }
    }

    /// Mixes A/B playback cleanly into Monitor bus
    public func mixPlayback(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard playing else { return }
        let src = playProcessed ? procSamples : rawSamples
        let avail = src.count - playCursor
        if avail <= 0 {
            playing = false
            return
        }
        let n = min(frames, avail)
        for i in 0..<n {
            let s = src[playCursor + i]
            left[i] += s
            right[i] += s
        }
        playCursor += n
        if playCursor >= src.count { playing = false }
    }

    private func analyze(raw: [Float], proc: [Float]) -> VoiceAnalysisReport {
        let rStats = measure(raw)
        let pStats = measure(proc)

        let verdict: String
        if rStats.peakDb > -2.0 {
            verdict = "Input clipping — dial Scarlett Gain 1 down slightly (aim for -12 to -6 dBFS peaks)."
        } else if rStats.peakDb < -26.0 {
            verdict = "Signal quiet (peak \(String(format: "%.1f", rStats.peakDb)) dBFS) — turn Scarlett Gain 1 up, or wire your dbx 286s → Rear Input 3."
        } else if rStats.snrDb >= 38.0 {
            verdict = "Clean straight-in SM7B! SNR \(String(format: "%.0f", rStats.snrDb)) dB → \(String(format: "%.0f", pStats.snrDb)) dB post-DSP (no dbx needed unless you want analog color)."
        } else {
            verdict = "Moderate floor (SNR \(String(format: "%.0f", rStats.snrDb)) dB) — VoxCore HPF+Gate cleaned it to \(String(format: "%.0f", pStats.snrDb)) dB; dbx 286s → Rear Input 3 will boost raw headroom further."
        }

        return VoiceAnalysisReport(
            durationSeconds: Double(raw.count) / sampleRate,
            rawPeakDb: rStats.peakDb,
            rawRmsDb: rStats.rmsDb,
            rawNoiseFloorDb: rStats.floorDb,
            rawSnrDb: rStats.snrDb,
            rawSub70Pct: rStats.sub70Pct,
            procPeakDb: pStats.peakDb,
            procRmsDb: pStats.rmsDb,
            procNoiseFloorDb: pStats.floorDb,
            procSnrDb: pStats.snrDb,
            procSub70Pct: pStats.sub70Pct,
            hardwareVerdict: verdict
        )
    }

    private struct Stats {
        let peakDb: Float
        let rmsDb: Float
        let floorDb: Float
        let snrDb: Float
        let sub70Pct: Float
    }

    private func measure(_ x: [Float]) -> Stats {
        func toDb(_ v: Float) -> Float { v > 1e-7 ? 20.0 * log10f(v) : -120.0 }
        var mean: Float = 0
        vDSP_meanv(x, 1, &mean, vDSP_Length(x.count))
        var ac = [Float](repeating: 0, count: x.count)
        var negMean = -mean
        vDSP_vsadd(x, 1, &negMean, &ac, 1, vDSP_Length(x.count))

        var peak: Float = 0
        vDSP_maxmgv(ac, 1, &peak, vDSP_Length(ac.count))
        var rms: Float = 0
        vDSP_rmsqv(ac, 1, &rms, vDSP_Length(ac.count))

        // Compute 100ms chunk RMS values to separate speech active level vs noise floor
        let chunk = 4800
        var chunkDb: [Float] = []
        var offset = 0
        while offset + chunk <= ac.count {
            var cRms: Float = 0
            ac.withUnsafeBufferPointer { ptr in
                vDSP_rmsqv(ptr.baseAddress!.advanced(by: offset), 1, &cRms, vDSP_Length(chunk))
            }
            chunkDb.append(toDb(cRms))
            offset += chunk
        }
        chunkDb.sort()
        let floorDb = chunkDb.isEmpty ? -90 : chunkDb[min(chunkDb.count - 1, max(0, chunkDb.count / 10))]
        let activeDb = chunkDb.isEmpty ? toDb(rms) : chunkDb[min(chunkDb.count - 1, (chunkDb.count * 85) / 100)]
        let snrDb = max(0, activeDb - floorDb)

        // Sub-70 Hz energy ratio using 4096-pt vDSP FFT on middle slice
        let nFFT = 4096
        var sub70Pct: Float = 0
        if ac.count >= nFFT, let setup = vDSP_create_fftsetup(12, FFTRadix(kFFTRadix2)) {
            defer { vDSP_destroy_fftsetup(setup) }
            let start = (ac.count - nFFT) / 2
            var win = [Float](repeating: 0, count: nFFT)
            vDSP_hann_window(&win, vDSP_Length(nFFT), Int32(vDSP_HANN_NORM))
            var seg = [Float](repeating: 0, count: nFFT)
            for i in 0..<nFFT { seg[i] = ac[start + i] * win[i] }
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
            sub70Pct = totalP > 1e-12 ? (subP / totalP) * 100.0 : 0
        }

        return Stats(peakDb: toDb(peak), rmsDb: toDb(rms), floorDb: floorDb, snrDb: snrDb, sub70Pct: sub70Pct)
    }
}
