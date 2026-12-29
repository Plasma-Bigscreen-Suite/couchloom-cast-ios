import CouchloomCore
import Foundation

/// Cuts the recorder's pieces, of whatever length, into the frames the TV takes (contract 17.3).
struct VoiceFramer: Sendable {
    /// The TV ends a turn that sends a shorter frame.
    static let minimumFrameBytes = 320

    private var rest = Data()

    /// The whole frames there are now; what is left waits for the next piece.
    mutating func add(_ piece: Data) -> [Data] {
        rest.append(piece)
        var frames: [Data] = []
        while rest.count >= VoiceAudioFormat.frameBytes {
            frames.append(Data(rest.prefix(VoiceAudioFormat.frameBytes)))
            rest = Data(rest.dropFirst(VoiceAudioFormat.frameBytes))
        }
        return frames
    }

    /// The last piece, filled with silence to the shortest frame the TV takes; nil when nothing is left.
    mutating func finish() -> Data? {
        guard !rest.isEmpty else { return nil }
        var last = rest
        rest = Data()
        while last.count < Self.minimumFrameBytes || last.count % 2 != 0 { last.append(0) }
        return last
    }
}

enum VoiceLevel {
    private static let quietDecibels = -55.0
    private static let loudDecibels = -10.0

    /// How loud 16-bit little-endian PCM is for the eye: 0 for silence and the noise of a room, 1 for
    /// loud speech close by.
    static func of(_ pcm: Data) -> Double {
        let bytes = [UInt8](pcm)
        let count = bytes.count / 2
        var sum = 0.0
        for index in 0..<count {
            let sample = Double(Int16(bitPattern: UInt16(bytes[2 * index]) | UInt16(bytes[2 * index + 1]) << 8))
            sum += sample * sample
        }
        guard sum > 0 else { return 0 }
        let decibels = 20 * log10((sum / Double(count)).squareRoot() / 32768)
        return min(max((decibels - quietDecibels) / (loudDecibels - quietDecibels), 0), 1)
    }
}
