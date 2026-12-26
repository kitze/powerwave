import XCTest
import CVoxDSP
@testable import VoxCoreCore

final class DSPTests: XCTestCase {
    func testDefaultParamsAndBypassUnity() {
        let p = vox_dsp_default_params()
        XCTAssertFalse(p.bypass_all)
        XCTAssertTrue(p.hpf_enabled)
        XCTAssertEqual(p.hpf_freq_hz, 80.0, accuracy: 0.01)

        guard let dsp = vox_dsp_create(48000) else {
            return XCTFail("vox_dsp_create returned nil")
        }
        defer { vox_dsp_destroy(dsp) }

        var bypass = p
        bypass.bypass_all = true
        vox_dsp_set_params(dsp, &bypass)

        var left = (0..<256).map { sinf(2 * .pi * 440 * Float($0) / 48000) * 0.4 }
        var right = left
        let expected = left
        vox_dsp_process_stereo(dsp, &left, &right, 256)

        for i in 0..<256 {
            XCTAssertEqual(left[i], expected[i], accuracy: 1e-6)
            XCTAssertEqual(right[i], expected[i], accuracy: 1e-6)
        }
    }

    func testHPF80HzAttenuates40HzRelativeTo1kHz() {
        func measureRMS(freq: Float) -> Float {
            let dsp = vox_dsp_create(48000)!
            defer { vox_dsp_destroy(dsp) }
            var p = vox_dsp_default_params()
            p.bypass_all = false
            p.input_gain_db = 0
            p.hpf_enabled = true
            p.hpf_freq_hz = 80
            p.gate_enabled = false
            p.eq_enabled = false
            p.deesser_enabled = false
            p.comp_enabled = false
            p.limiter_enabled = false
            vox_dsp_set_params(dsp, &p)

            let frames = 4800
            var left = (0..<frames).map { sinf(2 * .pi * freq * Float($0) / 48000) * 0.5 }
            var right = left
            vox_dsp_process_stereo(dsp, &left, &right, UInt32(frames))
            let tail = left.dropFirst(2400)
            let meanSq = tail.reduce(Float(0)) { $0 + $1 * $1 } / Float(tail.count)
            return sqrtf(meanSq)
        }

        let rms40 = measureRMS(freq: 40)
        let rms1k = measureRMS(freq: 1000)
        XCTAssertGreaterThan(rms1k, 0.30)
        XCTAssertLessThan(rms40, rms1k * 0.25, "24dB/oct 80Hz HPF must strongly attenuate 40Hz")
    }

    func testLimiterClampsCeilingAndResetKeepsLatestParams() {
        let dsp = vox_dsp_create(48000)!
        defer { vox_dsp_destroy(dsp) }

        var p = vox_dsp_default_params()
        p.input_gain_db = 12.0
        p.hpf_enabled = false
        p.gate_enabled = false
        p.eq_enabled = false
        p.deesser_enabled = false
        p.comp_enabled = false
        p.limiter_enabled = true
        p.limiter_ceiling_db = -1.0 // ~0.891 linear
        vox_dsp_set_params(dsp, &p)
        vox_dsp_reset(dsp, 48000)

        var left = (0..<1024).map { sinf(2 * .pi * 1000 * Float($0) / 48000) * 0.9 }
        var right = left
        vox_dsp_process_stereo(dsp, &left, &right, 1024)

        let maxAbs = left.map { abs($0) }.max() ?? 0
        let ceilingLin = powf(10.0, -1.0 / 20.0)
        XCTAssertLessThanOrEqual(maxAbs, ceilingLin + 1e-4)

        var snap = VoxMeterSnapshot()
        vox_dsp_read_meters(dsp, &snap)
        XCTAssertGreaterThan(snap.limiter_gr_db, 1.0)
    }

    func testRingBufferWriteReadAddClear() {
        let rb = vox_ring_create(1024)!
        defer { vox_ring_destroy(rb) }

        let inL: [Float] = [0.25, 0.5, -0.5, 0.75]
        let inR: [Float] = [0.1, -0.2, 0.3, -0.4]
        XCTAssertEqual(vox_ring_write(rb, inL, inR, 4), 4)
        XCTAssertEqual(vox_ring_available_read(rb), 4)

        var outL = [Float](repeating: 0, count: 4)
        var outR = [Float](repeating: 0, count: 4)
        XCTAssertEqual(vox_ring_read(rb, &outL, &outR, 4), 4)
        for i in 0..<4 {
            XCTAssertEqual(outL[i], inL[i], accuracy: 1e-6)
            XCTAssertEqual(outR[i], inR[i], accuracy: 1e-6)
        }
        XCTAssertEqual(vox_ring_available_read(rb), 0)

        XCTAssertEqual(vox_ring_write(rb, inL, inR, 4), 4)
        var mixL: [Float] = [1, 1, 1, 1]
        var mixR: [Float] = [1, 1, 1, 1]
        XCTAssertEqual(vox_ring_read_add(rb, &mixL, &mixR, 4, 0.5, 1.0), 4)
        XCTAssertEqual(mixL[0], 1.125, accuracy: 1e-6)
        XCTAssertEqual(mixR[0], 1.1, accuracy: 1e-6)

        XCTAssertEqual(vox_ring_write(rb, inL, inR, 4), 4)
        vox_ring_clear(rb)
        XCTAssertEqual(vox_ring_available_read(rb), 0)
    }

    func testAdaptiveRingBufferPrimesTracksDriftAndHandlesOverrun() {
        let rb = vox_ring_create(16384)!
        defer { vox_ring_destroy(rb) }

        let targetFill: UInt32 = 256
        var outL = [Float](repeating: 0, count: 64)
        var outR = [Float](repeating: 0, count: 64)

        var phase: Float = 0
        let phaseInc: Float = 2 * .pi * 440 / 48000
        func nextBlock(_ count: Int) -> [Float] {
            (0..<count).map { _ in
                let s = sinf(phase) * 0.4
                phase += phaseInc
                return s
            }
        }

        // Before target_fill is reached, adaptive reader holds cushion and returns 0
        let initBlock = nextBlock(128)
        XCTAssertEqual(vox_ring_write(rb, initBlock, initBlock, 128), 128)
        XCTAssertEqual(vox_ring_read_add_adaptive(rb, &outL, &outR, 64, 1.0, 1.0, targetFill), 0)
        XCTAssertEqual(vox_ring_underruns(rb), 0)

        // Prime cushion past targetFill with continuous 440Hz sine
        let prime = nextBlock(192) // total 320 >= 256
        XCTAssertEqual(vox_ring_write(rb, prime, prime, 192), 192)

        // Steady 64-frame blocks — zero underruns, smooth continuous output
        var prevSample: Float = 0
        for blk in 0..<24 {
            let src = nextBlock(64)
            _ = vox_ring_write(rb, src, src, 64)
            outL = [Float](repeating: 0, count: 64)
            outR = [Float](repeating: 0, count: 64)
            let consumed = vox_ring_read_add_adaptive(rb, &outL, &outR, 64, 1.0, 1.0, targetFill)
            XCTAssertEqual(consumed, 64)
            if blk >= 2 {
                XCTAssertLessThan(abs(outL[0] - prevSample), 0.15, "Adaptive output should remain smooth across blocks")
            }
            prevSample = outL[63]
        }
        XCTAssertEqual(vox_ring_underruns(rb), 0)

        // Inject burst exceeding target_fill * 4 + frames * 2 -> triggers overrun trim cleanly
        let burst = nextBlock(2048)
        XCTAssertEqual(vox_ring_write(rb, burst, burst, 2048), 2048)
        outL = [Float](repeating: 0, count: 64)
        outR = [Float](repeating: 0, count: 64)
        XCTAssertEqual(vox_ring_read_add_adaptive(rb, &outL, &outR, 64, 1.0, 1.0, targetFill), 64)
        XCTAssertGreaterThanOrEqual(vox_ring_overruns(rb), 1)
    }

    func testDeEsserAttenuatesSibilanceWithoutClicks() {
        let dsp = vox_dsp_create(48000)!
        defer { vox_dsp_destroy(dsp) }

        var p = vox_dsp_default_params()
        p.bypass_all = false
        p.input_gain_db = 0
        p.hpf_enabled = false
        p.gate_enabled = false
        p.eq_enabled = false
        p.deesser_enabled = true
        p.deesser_freq_hz = 6800
        p.deesser_threshold_db = -26
        p.deesser_max_cut_db = 8
        p.comp_enabled = false
        p.limiter_enabled = false
        vox_dsp_set_params(dsp, &p)

        let frames = 4096
        var left = (0..<frames).map { sinf(2 * .pi * 6800 * Float($0) / 48000) * 0.5 }
        var right = left
        vox_dsp_process_stereo(dsp, &left, &right, UInt32(frames))

        for s in left {
            XCTAssertTrue(s.isFinite)
        }
        var snap = VoxMeterSnapshot()
        vox_dsp_read_meters(dsp, &snap)
        XCTAssertGreaterThan(snap.deesser_gr_db, 1.0, "De-esser must reduce loud 6.8 kHz sibilance")
    }
}
