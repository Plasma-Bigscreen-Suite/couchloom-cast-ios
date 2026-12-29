import Foundation

/// The audio a voice turn sends: signed 16-bit little-endian PCM, 16 kHz, mono (contract 17.3).
public enum VoiceAudioFormat {
    public static let sampleRate = 16_000
    public static let channels = 1
    public static let bytesPerSecond = 32_000
    /// The best frame: 20 ms.
    public static let frameBytes = 640
}

public enum MicrophoneAuthorization: Sendable, Equatable {
    case undetermined
    case denied
    case granted
}

public enum MicrophoneError: Error, Sendable, Equatable {
    case notAuthorized
    /// No usable input: only a Bluetooth headset microphone is connected, or none at all.
    case noInput
    /// A call, Siri, another app, a route change or the app leaving the foreground took it.
    case interrupted
    case failed(String)
}

/// The device's microphone as a voice turn needs it. The implementation records only between
/// `start()` and `stop()`, never uses a Bluetooth headset's microphone and writes nothing to disk.
public protocol MicrophoneCapture: Sendable {
    func authorization() async -> MicrophoneAuthorization
    /// Shows the system prompt when the answer is not known yet.
    func requestAuthorization() async -> Bool
    /// Starts recording. The stream yields `VoiceAudioFormat` PCM in pieces of any even length and
    /// ends when `stop()` is called; it throws `MicrophoneError` when recording stops by itself.
    func start() async throws -> AsyncThrowingStream<Data, any Error>
    func stop() async
}
