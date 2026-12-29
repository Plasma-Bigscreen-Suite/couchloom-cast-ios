#if os(iOS)
    import AVFAudio
    import Foundation
    import Synchronization
    import Testing
    import UIKit

    @testable import CouchloomPlatform

    @Suite struct MicrophoneInterruptionsTests {
        private final class Count: Sendable {
            let value = Mutex(0)
        }

        /// How often a recording is interrupted by one notification.
        private func interruptions(
            _ name: Notification.Name, _ info: [String: UInt] = [:], engineIsRunning: Bool = false,
            stopped: Bool = false
        ) -> Int {
            let center = NotificationCenter()
            let count = Count()
            let watch = MicrophoneInterruptions(
                center: center, engineIsRunning: { engineIsRunning },
                onInterruption: { count.value.withLock { $0 += 1 } })
            if stopped { watch.stop() }
            center.post(name: name, object: nil, userInfo: info)
            watch.stop()
            return count.value.withLock { $0 }
        }

        @Test func aCallOrSiriInterruptsWhenItBegins() {
            let name = AVAudioSession.interruptionNotification
            let key = AVAudioSessionInterruptionTypeKey
            #expect(interruptions(name, [key: AVAudioSession.InterruptionType.began.rawValue]) == 1)
            #expect(interruptions(name, [key: AVAudioSession.InterruptionType.ended.rawValue]) == 0)
            #expect(interruptions(name) == 0)
        }

        @Test func onlyLosingTheInputInterruptsAmongRouteChanges() {
            let name = AVAudioSession.routeChangeNotification
            let key = AVAudioSessionRouteChangeReasonKey
            #expect(interruptions(name, [key: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue]) == 1)
            #expect(interruptions(name, [key: AVAudioSession.RouteChangeReason.categoryChange.rawValue]) == 0)
        }

        @Test func aResetOfTheAudioSystemInterrupts() {
            #expect(interruptions(AVAudioSession.mediaServicesWereLostNotification) == 1)
            #expect(interruptions(AVAudioSession.mediaServicesWereResetNotification) == 1)
        }

        @Test func aChangeThatStoppedTheEngineInterrupts() {
            #expect(interruptions(.AVAudioEngineConfigurationChange, engineIsRunning: false) == 1)
            #expect(interruptions(.AVAudioEngineConfigurationChange, engineIsRunning: true) == 0)
        }

        @Test func leavingTheAppInterrupts() {
            #expect(interruptions(UIApplication.didEnterBackgroundNotification) == 1)
        }

        @Test func nothingInterruptsAfterStop() {
            #expect(interruptions(UIApplication.didEnterBackgroundNotification, stopped: true) == 0)
        }

        @Test func aBluetoothHeadsetIsNoMicrophoneForUs() {
            #expect(MicrophoneInterruptions.isUsable([.builtInMic]))
            #expect(MicrophoneInterruptions.isUsable([.headsetMic]))
            #expect(MicrophoneInterruptions.isUsable([.usbAudio]))
            #expect(!MicrophoneInterruptions.isUsable([.bluetoothHFP]))
            #expect(!MicrophoneInterruptions.isUsable([]))
        }
    }
#endif
