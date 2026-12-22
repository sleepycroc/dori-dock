import DoriDockCore
import Foundation
import Testing

struct WAVEncoderTests {
    @Test func monoPCMHeaderDescribesLittleEndianPayload() throws {
        let wav = try WAVEncoder.encode(samples: [Int16(-2), 0x1234], sampleRate: 16000)
        #expect(wav.prefix(4) == Data("RIFF".utf8))
        #expect(Array(wav[4..<8]) == [40, 0, 0, 0])
        #expect(wav[8..<16] == Data("WAVEfmt ".utf8))
        #expect(Array(wav[16..<24]) == [16, 0, 0, 0, 1, 0, 1, 0])
        #expect(Array(wav[24..<32]) == [0x80, 0x3e, 0, 0, 0, 0x7d, 0, 0])
        #expect(Array(wav[32..<36]) == [2, 0, 16, 0])
        #expect(wav[36..<40] == Data("data".utf8))
        #expect(Array(wav[40...]) == [4, 0, 0, 0, 0xfe, 0xff, 0x34, 0x12])
    }

    @Test func normalizedSamplesClampAtBothPCMExtremes() throws {
        let samples: [Float] = [-2, -1, -0.5, 0, 0.5, 1, 2]
        let wav = try WAVEncoder.encode(samples: samples, sampleRate: 44100)
        #expect(Array(wav[24..<28]) == [0x44, 0xac, 0, 0])
        #expect(Array(wav.dropFirst(44)) == [
            0, 0x80, 0, 0x80, 0, 0xc0, 0, 0, 0, 0x40, 0xff, 0x7f, 0xff, 0x7f,
        ])
    }
}
