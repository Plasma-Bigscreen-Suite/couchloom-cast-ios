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
/// the stream, however that comes: `stop()`, an interruption, or nobody reading any more.
public actor EngineMicrophone: MicrophoneCapture {
    private let input: any AudioInput
    private var recording: (id: Int, output: AsyncThrowingStream<Data, any Error>.Continuation)?
    private var lastID = 0

    init(input: any AudioInput) {
        self.input = input
    }

    public func authorization() async -> MicrophoneAuthorization {
        input.authorization()
    }

    public func requestAuthorization() async -> Bool {
        await input.requestAuthorization()
    }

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
        recording = (id, output)
        return stream
    }

    public func stop() async {
        stopRecording()
    }

    private func stopRecording() {
        guard let recording else { return }
        self.recording = nil
        input.stop()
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
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: Self.format)
            converter?.downmix = true
        }
        // Whatever the ratio of the rates (at least 8 kHz), and what the resampler still held.
        let capacity = buffer.frameLength * 2 + 256
        guard buffer.format.sampleRate > 0, let converter,
            let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity)
        else { throw MicrophoneError.noInput }
        let next = Once(buffer)
        var failure: NSError?
        converter.convert(to: output, error: &failure) { _, status in
            let buffer = next.take()
            status.pointee = buffer == nil ? .noDataNow : .haveData
            return buffer
        }
        if let failure { throw failure }
        // s16le on every device this runs on: they are all little-endian.
        return Data(bytes: output.int16ChannelData![0], count: Int(output.frameLength) * 2)
    }

    /// Hands a buffer to the converter's callback exactly once.
    private final class Once: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?

        init(_ buffer: AVAudioPCMBuffer) {
            self.buffer = buffer
        }

        func take() -> AVAudioPCMBuffer? {
            defer { buffer = nil }
            return buffer
        }
    }
}
