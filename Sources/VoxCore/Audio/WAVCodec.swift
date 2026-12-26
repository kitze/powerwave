import Foundation

public struct WAVAudioData: Equatable {
    public let sampleRate: Double
    public let channels: Int
    public let left: [Float]
    public let right: [Float]

    public var frameCount: Int { left.count }

    public init(sampleRate: Double, channels: Int, left: [Float], right: [Float]) {
        self.sampleRate = sampleRate
        self.channels = channels
        self.left = left
        self.right = right
    }
}

public enum WAVCodecError: Error, LocalizedError {
    case frameCountMismatch
    case emptyAudio
    case invalidHeader
    case unsupportedFormat(audioFormat: UInt16, bitsPerSample: UInt16)
    case truncatedData

    public var errorDescription: String? {
        switch self {
        case .frameCountMismatch: return "WAV left/right frame counts do not match"
        case .emptyAudio: return "Cannot write empty audio to WAV"
        case .invalidHeader: return "Invalid RIFF/WAVE header"
        case .unsupportedFormat(let fmt, let bps): return "Unsupported WAV format (\(fmt), \(bps)-bit)"
        case .truncatedData: return "WAV data chunk is truncated"
        }
    }
}

/// Zero-dependency RIFF/WAVE 24-bit PCM encoder and 16/24-bit PCM + 32-bit IEEE float decoder.
public enum WAVCodec {
    public static func write24BitStereoWAV(
        left: [Float],
        right: [Float],
        sampleRate: Double,
        to url: URL
    ) throws {
        guard left.count == right.count else { throw WAVCodecError.frameCountMismatch }
        guard !left.isEmpty else { throw WAVCodecError.emptyAudio }

        let channels: UInt16 = 2
        let bitsPerSample: UInt16 = 24
        let bytesPerSample = Int(bitsPerSample / 8)
        let blockAlign: UInt16 = channels * UInt16(bytesPerSample)
        let srInt = UInt32(max(8000, Int(sampleRate.rounded())))
        let byteRate: UInt32 = srInt * UInt32(blockAlign)
        let dataSize = UInt32(left.count * Int(blockAlign))
        let riffSize = UInt32(36) + dataSize

        var data = Data()
        data.reserveCapacity(44 + Int(dataSize))

        func appendASCII(_ s: String) {
            data.append(contentsOf: s.utf8)
        }
        func appendLE<T: FixedWidthInteger>(_ v: T) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE(riffSize)
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE(UInt32(16))         // PCM fmt chunk size
        appendLE(UInt16(1))          // audioFormat = PCM
        appendLE(channels)
        appendLE(srInt)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        appendASCII("data")
        appendLE(dataSize)

        let scale: Float = 8_388_607.0 // 2^23 - 1
        var bytes = [UInt8](repeating: 0, count: Int(dataSize))
        for i in 0..<left.count {
            let lClamped = max(-1.0, min(1.0, left[i]))
            let rClamped = max(-1.0, min(1.0, right[i]))
            let lInt = Int32((lClamped * scale).rounded())
            let rInt = Int32((rClamped * scale).rounded())
            let base = i * 6
            bytes[base + 0] = UInt8(truncatingIfNeeded: lInt)
            bytes[base + 1] = UInt8(truncatingIfNeeded: lInt >> 8)
            bytes[base + 2] = UInt8(truncatingIfNeeded: lInt >> 16)
            bytes[base + 3] = UInt8(truncatingIfNeeded: rInt)
            bytes[base + 4] = UInt8(truncatingIfNeeded: rInt >> 8)
            bytes[base + 5] = UInt8(truncatingIfNeeded: rInt >> 16)
        }
        data.append(contentsOf: bytes)

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    public static func readWAV(from url: URL) throws -> WAVAudioData {
        let data = try Data(contentsOf: url)
        guard data.count >= 44 else { throw WAVCodecError.invalidHeader }
        guard String(data: data.subdata(in: 0..<4), encoding: .ascii) == "RIFF",
              String(data: data.subdata(in: 8..<12), encoding: .ascii) == "WAVE" else {
            throw WAVCodecError.invalidHeader
        }

        func readU16(_ offset: Int) -> UInt16 {
            UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
        }
        func readU32(_ offset: Int) -> UInt32 {
            UInt32(data[offset])
                | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16)
                | (UInt32(data[offset + 3]) << 24)
        }

        var audioFormat: UInt16 = 0
        var numChannels: UInt16 = 0
        var sampleRate: UInt32 = 0
        var bitsPerSample: UInt16 = 0
        var dataOffset: Int?
        var dataLength: Int = 0

        var cursor = 12
        while cursor + 8 <= data.count {
            let chunkID = String(data: data.subdata(in: cursor..<(cursor + 4)), encoding: .ascii) ?? ""
            let chunkSize = Int(readU32(cursor + 4))
            let payloadStart = cursor + 8
            guard payloadStart + chunkSize <= data.count else { throw WAVCodecError.truncatedData }

            if chunkID == "fmt " && chunkSize >= 16 {
                audioFormat = readU16(payloadStart)
                numChannels = readU16(payloadStart + 2)
                sampleRate = readU32(payloadStart + 4)
                bitsPerSample = readU16(payloadStart + 14)
            } else if chunkID == "data" {
                dataOffset = payloadStart
                dataLength = chunkSize
            }

            cursor = payloadStart + chunkSize + (chunkSize & 1)
        }

        guard let start = dataOffset, numChannels >= 1, sampleRate > 0 else {
            throw WAVCodecError.invalidHeader
        }
        guard (audioFormat == 1 && (bitsPerSample == 16 || bitsPerSample == 24))
            || (audioFormat == 3 && bitsPerSample == 32) else {
            throw WAVCodecError.unsupportedFormat(audioFormat: audioFormat, bitsPerSample: bitsPerSample)
        }

        let bytesPerSample = Int(bitsPerSample / 8)
        let frameStride = Int(numChannels) * bytesPerSample
        let frameCount = dataLength / frameStride

        var left = [Float](repeating: 0, count: frameCount)
        var right = [Float](repeating: 0, count: frameCount)

        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }

            func decodeSample(at offset: Int) -> Float {
                if audioFormat == 1 && bitsPerSample == 16 {
                    let lo = UInt16(base[offset])
                    let hi = UInt16(base[offset + 1])
                    let s = Int16(bitPattern: lo | (hi << 8))
                    return Float(s) / 32768.0
                } else if audioFormat == 1 && bitsPerSample == 24 {
                    var v = Int32(base[offset])
                        | (Int32(base[offset + 1]) << 8)
                        | (Int32(base[offset + 2]) << 16)
                    if (v & 0x800000) != 0 {
                        v |= ~0xFFFFFF
                    }
                    return Float(v) / 8_388_607.0
                } else {
                    let bits = UInt32(base[offset])
                        | (UInt32(base[offset + 1]) << 8)
                        | (UInt32(base[offset + 2]) << 16)
                        | (UInt32(base[offset + 3]) << 24)
                    return Float(bitPattern: bits)
                }
            }

            for i in 0..<frameCount {
                let frameOff = start + i * frameStride
                let l = decodeSample(at: frameOff)
                let r = numChannels >= 2 ? decodeSample(at: frameOff + bytesPerSample) : l
                left[i] = l
                right[i] = r
            }
        }

        return WAVAudioData(sampleRate: Double(sampleRate), channels: Int(numChannels), left: left, right: right)
    }
}
