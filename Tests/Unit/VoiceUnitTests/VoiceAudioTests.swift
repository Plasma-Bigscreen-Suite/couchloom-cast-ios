import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomVoice

struct VoiceAudioTests {
    /// One second of tone is 50 frames of 20 ms, byte for byte, however the recorder cuts it.
    @Test(arguments: [2, 640, 1000, 3200, 32_000])
    func framesAreTwentyMillisecondsWhateverTheRecorderGives(_ size: Int) throws {
        let tone = try ContractFixtures.data("voice/tone-1s.pcm")
        var framer = VoiceFramer()
        var frames: [Data] = []
        for start in stride(from: 0, to: tone.count, by: size) {
            frames += framer.add(tone[start..<min(start + size, tone.count)])
        }
        #expect(frames.count == 50)
        #expect(frames.allSatisfy { $0.count == 640 })
        #expect(frames.reduce(Data(), +) == tone)
        #expect(framer.finish() == nil)
    }

    @Test(arguments: [(2, 320), (318, 320), (320, 320), (500, 500), (638, 638), (3, 320), (401, 402)])
    func aShortLastPieceIsFilledWithSilence(_ count: Int, _ sent: Int) {
        var framer = VoiceFramer()
        let piece = Data(repeating: 7, count: count)
        #expect(framer.add(piece).isEmpty)
        let last = framer.finish()
        #expect(last == piece + Data(repeating: 0, count: sent - count))
        #expect(framer.finish() == nil)
    }

    @Test func theLevelIsForTheEye() throws {
        func square(_ amplitude: Int16) -> Data {
            (0..<320).reduce(into: Data()) { data, index in
                withUnsafeBytes(of: (index % 2 == 0 ? amplitude : -amplitude).littleEndian) {
                    data.append(contentsOf: $0)
                }
            }
        }
        #expect(VoiceLevel.of(Data()) == 0)
        #expect(VoiceLevel.of(Data(repeating: 0, count: 640)) == 0)
        #expect(VoiceLevel.of(square(20)) == 0, "the noise of a room")
        #expect(VoiceLevel.of(square(32_000)) == 1)
        // -20 dB lies 35 of 45 dB above quiet.
        #expect(abs(VoiceLevel.of(square(3277)) - 35.0 / 45) < 0.001)
        #expect(VoiceLevel.of(try ContractFixtures.data("voice/tone-1s.pcm")) > 0.5)
    }
}
