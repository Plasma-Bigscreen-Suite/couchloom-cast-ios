@preconcurrency import AVFAudio
import CouchloomCore
import Foundation
import Testing

@testable import CouchloomPlatform

/// An input the test speaks into.
private final class FakeInput: AudioInput {
    private struct State {
        var authorization = MicrophoneAuthorization.granted
        var failure: (any Error)?
        var onBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)?
        var onInterruption: (@Sendable () -> Void)?
        var starts = 0
        var stops = 0
    }

    private let state = Locked(State())

    var isOpen: Bool { state.withLock { $0.onBuffer != nil } }
    var starts: Int { state.withLock { $0.starts } }

    func set(_ authorization: MicrophoneAuthorization) { state.withLock { $0.authorization = authorization } }
    func fail(with error: any Error) { state.withLock { $0.failure = error } }

    func hear(_ buffer: AVAudioPCMBuffer) { state.withLock { $0.onBuffer }?(buffer) }
    func interrupt() { state.withLock { $0.onInterruption }?() }

    func authorization() -> MicrophoneAuthorization { state.withLock { $0.authorization } }

    func requestAuthorization() async -> Bool {
        state.withLock { state in
            state.authorization = .granted
            return true
        }
    }

    func start(
        onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void, onInterruption: @escaping @Sendable () -> Void
    ) throws {
        try state.withLock { state in
            if let failure = state.failure { throw failure }
            state.starts += 1
            state.onBuffer = onBuffer
            state.onInterruption = onInterruption
        }
    }

    func stop() {
        state.withLock { state in
            state.stops += 1
            state.onBuffer = nil
            state.onInterruption = nil
        }
    }
}

private func buffer(rate: Double, channels: AVAudioChannelCount = 1, frames: Int, value: (Int) -> Float)
    -> AVAudioPCMBuffer
{
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
    buffer.frameLength = AVAudioFrameCount(frames)
    for channel in 0..<Int(channels) {
        for frame in 0..<frames { buffer.floatChannelData![channel][frame] = value(frame) }
    }
    return buffer
}

private func samples(_ data: Data) -> [Int16] {
    data.withUnsafeBytes { raw in
        (0..<(data.count / 2)).map { raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self) }
    }
}

@Suite(.timeLimit(.minutes(1))) struct EngineMicrophoneTests {
    private let input = FakeInput()

    private func eventuallyClosed() async throws -> Bool {
        for _ in 0..<2000 where input.isOpen { try await Task.sleep(for: .milliseconds(2)) }
        return !input.isOpen
    }

    @Test func whatIsHeardArrivesUntilStop() async throws {
        let microphone = EngineMicrophone(input: input)
        let stream = try await microphone.start()
        input.hear(buffer(rate: 16_000, frames: 320) { _ in 0.5 })
        await microphone.stop()
        var heard = Data()
        for try await piece in stream { heard += piece }
        #expect(heard.count == VoiceAudioFormat.frameBytes)
        #expect(samples(heard).allSatisfy { abs(Int($0) - 16_384) < 4 })
        #expect(!input.isOpen)
        await microphone.stop()
    }

    @Test func theLastSyllableIsHandedOverByStop() async throws {
        let microphone = EngineMicrophone(input: input)
        let stream = try await microphone.start()
        input.hear(buffer(rate: 48_000, frames: 48_000) { $0 < 47_900 ? 0 : 0.5 })
        await microphone.stop()
        #expect(!input.isOpen)
        var heard = Data()
        for try await piece in stream { heard += piece }
        #expect((15_990...16_010).contains(heard.count / 2))
        #expect(samples(heard).suffix(20).contains { $0 > 10_000 })
    }

    @Test func stopAfterAnErrorReturnsWithTheMicrophoneFree() async throws {
        let microphone = EngineMicrophone(input: input)
        let stream = try await microphone.start()
        input.hear(buffer(rate: 48_000, frames: 4_800) { _ in 0.5 })
        input.interrupt()
        await microphone.stop()
        #expect(!input.isOpen)
        await #expect(throws: MicrophoneError.interrupted) { for try await _ in stream {} }
        await microphone.stop()
        // The next turn starts as if nothing had happened.
        _ = try await microphone.start()
        #expect(input.isOpen)
        await microphone.stop()
    }

    @Test func withoutPermissionTheInputIsNotOpened() async {
        input.set(.undetermined)
        let microphone = EngineMicrophone(input: input)
        #expect(await microphone.authorization() == .undetermined)
        await #expect(throws: MicrophoneError.notAuthorized) { _ = try await microphone.start() }
        #expect(input.starts == 0)
        #expect(await microphone.authorization() == .undetermined, "start() must not ask")
        #expect(await microphone.requestAuthorization())
        #expect(await microphone.authorization() == .granted)
    }

    @Test func anInterruptionEndsTheRecordingAndClosesTheInput() async throws {
        let microphone = EngineMicrophone(input: input)
        let stream = try await microphone.start()
        input.interrupt()
        await #expect(throws: MicrophoneError.interrupted) { for try await _ in stream {} }
        #expect(try await eventuallyClosed())
    }

    @Test func aReaderThatStopsReadingClosesTheInput() async throws {
        let microphone = EngineMicrophone(input: input)
        let stream = try await microphone.start()
        let reader = Task { for try await _ in stream {} }
        reader.cancel()
        _ = await reader.result
        #expect(try await eventuallyClosed())
    }

    @Test func aSecondStartEndsTheFirstAndIsNotEndedByIt() async throws {
        let microphone = EngineMicrophone(input: input)
        let first = try await microphone.start()
        let second = try await microphone.start()
        for try await _ in first {}
        try await Task.sleep(for: .milliseconds(20))
        #expect(input.isOpen)
        #expect(input.starts == 2)
        await microphone.stop()
        for try await _ in second {}
    }

    @Test func anInputThatDoesNotOpenIsReported() async {
        let microphone = EngineMicrophone(input: input)
        input.fail(with: MicrophoneError.noInput)
        await #expect(throws: MicrophoneError.noInput) { _ = try await microphone.start() }
        let other = CocoaError(.featureUnsupported)
        input.fail(with: other)
        await #expect(throws: MicrophoneError.failed(other.localizedDescription)) { _ = try await microphone.start() }
    }

    @Test func aBufferThatCannotBeConvertedEndsTheRecording() async throws {
        let microphone = EngineMicrophone(input: input)
        let stream = try await microphone.start()
        input.hear(bufferWithoutARate())
        await #expect(throws: MicrophoneError.noInput) { for try await _ in stream {} }
    }

    /// What an input that is not there describes itself as.
    private func bufferWithoutARate() -> AVAudioPCMBuffer {
        var description = AudioStreamBasicDescription(
            mSampleRate: 0, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32,
            mReserved: 0)
        return AVAudioPCMBuffer(pcmFormat: AVAudioFormat(streamDescription: &description)!, frameCapacity: 16)!
    }
}

@Suite struct VoiceConverterTests {
    @Test(arguments: [(48_000.0, 1), (44_100.0, 2), (24_000.0, 1)])
    func aToneKeepsItsLengthAndPitch(rate: Double, channels: Int) throws {
        let converter = VoiceConverter()
        let piece = Int(rate / 50)
        var heard: [Int16] = []
        for index in 0..<50 {
            heard += samples(
                try converter.convert(
                    buffer(rate: rate, channels: AVAudioChannelCount(channels), frames: piece) { frame in
                        0.5 * Float(sin(2 * .pi * 440 * Double(index * piece + frame) / rate))
                    }))
        }
        // The resampler holds a little back; with it, it is one second.
        #expect(heard.count < 16_000 || rate == 16_000)
        heard += samples(converter.finish())
        #expect((15_990...16_010).contains(heard.count))
        #expect(converter.finish().isEmpty)
        let crossings = zip(heard, heard.dropFirst()).count { $0 < 0 && $1 >= 0 }
        #expect((430...441).contains(crossings))
        #expect((14_000...18_500).contains(Int(heard.max() ?? 0)))
    }

    @Test func aChangedInputFormatIsFollowed() throws {
        let converter = VoiceConverter()
        #expect(try converter.convert(buffer(rate: 16_000, frames: 320) { _ in 0 }).count == 640)
        #expect(try !converter.convert(buffer(rate: 48_000, frames: 4_800) { _ in 0 }).isEmpty)
    }
}
