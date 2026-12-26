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
}
