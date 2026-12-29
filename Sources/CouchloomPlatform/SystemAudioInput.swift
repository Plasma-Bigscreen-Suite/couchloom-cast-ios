#if os(iOS)
    @preconcurrency import AVFAudio
    import CouchloomCore
    import Foundation

    extension EngineMicrophone {
        /// The device's own microphone, or a wired or USB one.
        public init() {
            self.init(input: SystemAudioInput())
        }
    }

    /// `AVAudioSession` and `AVAudioEngine`. Only a device has a microphone, so this file is left out
    /// of the coverage gate (docs/COVERAGE.md) and holds the calls and nothing else.
    final class SystemAudioInput: AudioInput, @unchecked Sendable {
        private let lock = NSLock()
        private var engine: AVAudioEngine?
        private var interruptions: MicrophoneInterruptions?

        func authorization() -> MicrophoneAuthorization {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: .granted
            case .undetermined: .undetermined
            default: .denied
            }
        }

        func requestAuthorization() async -> Bool {
            await AVAudioApplication.requestRecordPermission()
        }

        func start(
            onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
            onInterruption: @escaping @Sendable () -> Void
        ) throws {
            lock.lock()
            defer { lock.unlock() }
            let session = AVAudioSession.sharedInstance()
            // No Bluetooth option: a headset's microphone is not used.
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true)
            guard MicrophoneInterruptions.isUsable(session.currentRoute.inputs.map(\.portType)) else {
                throw MicrophoneError.noInput
            }
            let engine = AVAudioEngine()
            let format = engine.inputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw MicrophoneError.noInput }
            engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
                onBuffer(buffer)
            }
            self.engine = engine
            nonisolated(unsafe) let watched = engine
            interruptions = MicrophoneInterruptions(
                engineIsRunning: { watched.isRunning }, onInterruption: onInterruption)
            engine.prepare()
            try engine.start()
        }

        func stop() {
            lock.lock()
            defer { lock.unlock() }
            interruptions?.stop()
            interruptions = nil
            engine?.inputNode.removeTap(onBus: 0)
            engine?.stop()
            engine = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
#endif
