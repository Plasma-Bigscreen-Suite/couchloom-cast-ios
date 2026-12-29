#if os(iOS)
    import AVFAudio
    import UIKit

    /// Watches for everything that takes the microphone from a recording: a call or Siri, the input
    /// being unplugged, a reset of the audio system, the engine stopping itself, and the app going to
    /// the background.
    final class MicrophoneInterruptions: @unchecked Sendable {
        private let center: NotificationCenter
        private var observers: [any NSObjectProtocol] = []

        init(
            center: NotificationCenter = .default, engineIsRunning: @escaping @Sendable () -> Bool,
            onInterruption: @escaping @Sendable () -> Void
        ) {
            self.center = center
            let causes: [(Notification.Name, @Sendable (Notification) -> Bool)] = [
                (AVAudioSession.interruptionNotification, Self.begins),
                (AVAudioSession.routeChangeNotification, Self.removesTheInput),
                (AVAudioSession.mediaServicesWereLostNotification, { _ in true }),
                (AVAudioSession.mediaServicesWereResetNotification, { _ in true }),
                // Sent for every change of format; only some of them stop the engine.
                (.AVAudioEngineConfigurationChange, { _ in !engineIsRunning() }),
                (UIApplication.didEnterBackgroundNotification, { _ in true }),
            ]
            observers = causes.map { name, takesTheMicrophone in
                center.addObserver(forName: name, object: nil, queue: nil) { notification in
                    if takesTheMicrophone(notification) { onInterruption() }
                }
            }
        }

        func stop() {
            for observer in observers { center.removeObserver(observer) }
            observers = []
        }

        private static func begins(_ notification: Notification) -> Bool {
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            return type == AVAudioSession.InterruptionType.began.rawValue
        }

        private static func removesTheInput(_ notification: Notification) -> Bool {
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            return reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
        }

        /// Whether a route has a microphone the app may use: any but a Bluetooth headset's.
        static func isUsable(_ inputs: [AVAudioSession.Port]) -> Bool {
            inputs.contains { ![.bluetoothHFP, .bluetoothLE].contains($0) }
        }
    }
#endif
