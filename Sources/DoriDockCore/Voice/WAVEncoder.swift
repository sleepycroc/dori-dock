import Foundation

public enum WAVEncoder {
    public enum EncodingError: Error { case invalidSampleRate, recordingTooLong }

    public static func encode(samples: [Float], sampleRate: Int) throws -> Data {
        let pcm = samples.map { sample -> Int16 in
            guard !sample.isNaN else { return 0 }
            let level = min(1, max(-1, sample))
            return Int16((level * (level < 0 ? 32768 : 32767)).rounded())
        }
        return try encode(samples: pcm, sampleRate: sampleRate)
    }

    public static func encode(samples: [Int16], sampleRate: Int) throws -> Data {
        guard let rate = UInt32(exactly: sampleRate), rate > 0, rate <= UInt32.max / 2 else {
            throw EncodingError.invalidSampleRate
        }
        guard samples.count <= Int((UInt32.max - 36) / 2) else {
            throw EncodingError.recordingTooLong
        }
        let size = UInt32(samples.count) * 2
        var data = Data(capacity: 44 + Int(size))
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        append(36 + size)
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1)) // PCM
        append(UInt16(1)) // Mono
        append(rate)
        append(rate * 2)
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(size)
        for sample in samples { append(sample) }
        return data
    }
}
