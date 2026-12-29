@preconcurrency import AVFAudio
import CouchloomCore
import Foundation

/// The calls into the audio system, so that what a recording does is tested without a microphone.
protocol AudioInput: Sendable {
    func authorization() -> MicrophoneAuthorization
    func requestAuthorization() async -> Bool
    /// Opens the input. `onBuffer` is called on the audio thread with what it hears, in the input's
    /// own format; `onInterruption` when the system takes the input away.
    func start(
        onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void, onInterruption: @escaping @Sendable () -> Void
    ) throws
    func stop()
}

/// The microphone for one voice turn at a time. It is open only between `start()` and the end of
/// the stream, however that comes: `stop()`, an interruption, or nobody reading any more. After
/// `stop()` the stream still yields what was heard until then, to the last sample, and then ends.
public actor EngineMicrophone: MicrophoneCapture {
    private let input: any AudioInput
    private var recording: Recording?
    private var lastID = 0

    private struct Recording {
        var id: Int
        var output: AsyncThrowingStream<Data, any Error>.Continuation
        var converter: VoiceConverter
    }

    init(input: any AudioInput) {
        self.input = input
    }

    public func authorization() async -> MicrophoneAuthorization {
        input.authorization()
    }

    public func requestAuthorization() async -> Bool {
        await input.requestAuthorization()
    }

    /// Never asks for permission: without it, it throws `MicrophoneError.notAuthorized`.
    public func start() async throws -> AsyncThrowingStream<Data, any Error> {
        guard input.authorization() == .granted else { throw MicrophoneError.notAuthorized }
        stopRecording()
        lastID += 1
        let id = lastID
        let (stream, output) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
        output.onTermination = { [weak self] _ in Task { await self?.ended(id) } }
        let converter = VoiceConverter()
        do {
            try input.start(
                onBuffer: { buffer in
                    do {
                        let piece = try converter.convert(buffer)
                        if !piece.isEmpty { output.yield(piece) }
                    } catch {
                        output.finish(throwing: Self.microphoneError(error))
                    }
                },
                onInterruption: { output.finish(throwing: MicrophoneError.interrupted) })
        } catch {
            input.stop()
            throw Self.microphoneError(error)
        }
        recording = Recording(id: id, output: output, converter: converter)
        return stream
    }

    /// Returns once the microphone is free, also when the recording had already ended by itself.
    public func stop() async {
        stopRecording()
    }

    private func stopRecording() {
        guard let recording else { return }
        self.recording = nil
        input.stop()
        // The input is closed, so nothing comes after this. A stream that already ended ignores it.
        let rest = recording.converter.finish()
        if !rest.isEmpty { recording.output.yield(rest) }
        recording.output.finish()
    }

    /// The stream of recording `id` is over. A newer one must not be stopped by it.
    private func ended(_ id: Int) {
        if recording?.id == id { stopRecording() }
    }

    private static func microphoneError(_ error: any Error) -> MicrophoneError {
        error as? MicrophoneError ?? .failed(error.localizedDescription)
    }
}

/// Turns the input's buffers into `VoiceAudioFormat`. One per recording: the resampler carries the
/// end of a buffer over into the next one.
final class VoiceConverter: @unchecked Sendable {
    private static let format = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: Double(VoiceAudioFormat.sampleRate),
        channels: AVAudioChannelCount(VoiceAudioFormat.channels), interleaved: true)!

    private let lock = NSLock()
    private var converter: AVAudioConverter?

    func convert(_ buffer: AVAudioPCMBuffer) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard buffer.format.sampleRate > 0 else { throw MicrophoneError.noInput }
        var data = Data()
        if converter?.inputFormat != buffer.format {
            data = drain()
            converter = AVAudioConverter(from: buffer.format, to: Self.format)
            converter?.downmix = true
        }
        guard let converter else { throw MicrophoneError.noInput }
        // Enough whatever the ratio of the rates (at least 8 kHz), with what the resampler held.
        return try data + Self.run(converter, buffer, then: .noDataNow, capacity: buffer.frameLength * 2 + 256)
    }

    /// What the resampler still holds: the last few milliseconds. The recording is over then.
    func finish() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return drain()
    }

    private func drain() -> Data {
        defer { converter = nil }
        return converter.flatMap { try? Self.run($0, nil, then: .endOfStream, capacity: 4096) } ?? Data()
    }

    private static func run(
        _ converter: AVAudioConverter, _ buffer: AVAudioPCMBuffer?, then end: AVAudioConverterInputStatus,
        capacity: AVAudioFrameCount
    ) throws -> Data {
        let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)!
        let next = Once(buffer)
        var failure: NSError?
        converter.convert(to: output, error: &failure) { _, status in
            let buffer = next.take()
            status.pointee = buffer == nil ? end : .haveData
            return buffer
        }
        if let failure { throw failure }
        // s16le on every device this runs on: they are all little-endian.
        return Data(bytes: output.int16ChannelData![0], count: Int(output.frameLength) * 2)
    }

    /// Hands a buffer to the converter's callback exactly once.
    private final class Once: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?

        init(_ buffer: AVAudioPCMBuffer?) {
            self.buffer = buffer
        }

        func take() -> AVAudioPCMBuffer? {
            defer { buffer = nil }
            return buffer
        }
    }
}
