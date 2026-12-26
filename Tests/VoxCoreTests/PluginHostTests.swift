import XCTest
import AudioToolbox
@testable import VoxCoreCore

final class PluginHostTests: XCTestCase {
    func testAUSoundIsolationLoadsBussesEnabledWetDryAndStatePersistence() async throws {
        let plugin = PluginScanner.appleSoundIsolationPlugin()
        let inst = HostedPluginInstance(slotID: "ane-test", info: plugin, bypassed: false)
        let loaded = await inst.load(sampleRate: 48000, maxFrames: 1024)
        XCTAssertTrue(loaded, "AUSoundIsolation should instantiate and allocate render resources")

        guard let unit = inst.auUnit else {
            return XCTFail("auUnit nil after load")
        }
        XCTAssertTrue(unit.inputBusses[0].isEnabled, "inputBusses[0] must be enabled to avoid -10876")
        XCTAssertTrue(unit.outputBusses[0].isEnabled, "outputBusses[0] must be enabled to avoid -10876")

        // Verify calibrated Wet/Dry Mix mapping (0..1 -> 0..100, never negative)
        inst.setFirstParameterNormalized(0.0)
        XCTAssertEqual(unit.parameterTree?.parameter(withAddress: 0)?.value ?? -999, 0.0, accuracy: 0.1)
        inst.setFirstParameterNormalized(0.65)
        XCTAssertEqual(unit.parameterTree?.parameter(withAddress: 0)?.value ?? -999, 65.0, accuracy: 0.1)
        inst.setFirstParameterNormalized(1.0)
        XCTAssertEqual(unit.parameterTree?.parameter(withAddress: 0)?.value ?? -999, 100.0, accuracy: 0.1)

        // Render 40 blocks of 256 frames (213ms > ~76ms latency) of pure white noise at 100% wet
        var seed: UInt32 = 42
        var inputRMSAcc: Double = 0
        var outputRMSAcc: Double = 0
        var measuredSamples = 0

        for blk in 0..<40 {
            var left = [Float](repeating: 0, count: 256)
            var right = [Float](repeating: 0, count: 256)
            for i in 0..<256 {
                seed = seed &* 1664525 &+ 1013904223
                let n = (Float(seed & 0xFFFF) / 32768.0 - 1.0) * 0.25
                left[i] = n
                right[i] = n
                if blk >= 25 {
                    inputRMSAcc += Double(n * n)
                }
            }
            left.withUnsafeMutableBufferPointer { lPtr in
                right.withUnsafeMutableBufferPointer { rPtr in
                    inst.processStereo(left: lPtr.baseAddress!, right: rPtr.baseAddress!, frames: 256)
                }
            }
            XCTAssertEqual(inst.lastRenderStatus, noErr, "AUSoundIsolation must not fail with -10876")
            if blk >= 25 {
                for i in 0..<256 {
                    outputRMSAcc += Double(left[i] * left[i])
                }
                measuredSamples += 256
            }
        }

        let inRMS = sqrt(inputRMSAcc / Double(measuredSamples))
        let outRMS = sqrt(outputRMSAcc / Double(measuredSamples))
        XCTAssertLessThan(outRMS, inRMS * 0.2, "100% wet AUSoundIsolation should heavily attenuate pure white noise")

        // State capture + readable params + reload round-trip
        inst.setFirstParameterNormalized(0.73)
        let readable = inst.captureReadableParameters()
        XCTAssertEqual(readable["Wet/Dry Mix"] ?? -999, 73.0, accuracy: 0.2)
        let savedState = inst.captureStateBase64()
        XCTAssertNotNil(savedState)
        inst.unload()

        let reloaded = HostedPluginInstance(slotID: "ane-reload", info: plugin, bypassed: false)
        let ok = await reloaded.load(sampleRate: 48000, maxFrames: 1024, stateBase64: savedState)
        XCTAssertTrue(ok)
        XCTAssertEqual(reloaded.captureReadableParameters()["Wet/Dry Mix"] ?? -999, 73.0, accuracy: 0.5)
        reloaded.unload()
    }
}
