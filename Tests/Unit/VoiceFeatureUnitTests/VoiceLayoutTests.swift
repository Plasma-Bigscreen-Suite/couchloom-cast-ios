import CouchloomVoice
import SwiftUI
import Testing

@testable import CouchloomFeatures
@testable import CouchloomUI

#if os(macOS)
    import AppKit

    /// Every state of the voice and mirroring screens can be drawn, on the Mac of a developer too. What they
    /// say is checked by the UI tests, how they look in the rendered screens.
    @MainActor @Suite(.serialized) struct VoiceLayoutTests {
        private func laidOut(_ view: some View, sourceLocation: SourceLocation = #_sourceLocation) async throws {
            let host = NSHostingView(rootView: view)
            host.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
            host.layoutSubtreeIfNeeded()
            let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: picture)
            let pixels = try #require(picture.bitmapData)
            let first = pixels[0]
            let isDrawn = (0..<picture.bytesPerRow * picture.pixelsHigh).contains { pixels[$0] != first }
            #expect(isDrawn, sourceLocation: sourceLocation)
            window.contentView = nil
        }

        private func model(_ change: (AssistantModel) -> Void = { _ in }) async throws -> AssistantModel {
            let model = AssistantModel(try await offlineContext())
            model.facts = .ready
            change(model)
            return model
        }

        @Test func thePanel() async throws {
            let states: [VoiceTurnState] = [
                .init(), .init(.listening) { $0.isRecording = true }, .init(.processing) { $0.transcript = "is it" },
                .answered("Six degrees"), .answered(nil), .init(.ended(.failed(VoiceProblem(.busy)))),
            ]
            for state in states {
                for canSpeak in [true, false] {
                    let model = try await model {
                        $0.state = state
                        $0.facts.status?.allowsAudio = canSpeak
                    }
                    try await laidOut(AssistantPanel(model: model) {})
                }
            }
        }

        @Test func theEntriesAndTheSettings() async throws {
            let context = try await offlineContext()
            let model = AssistantModel.of(context)
            try await laidOut(List { AssistantSettings(context: context) }.overlay { Color.red.frame(width: 9) })
            model.facts = .ready
            for denied in [true, false] {
                model.facts.microphoneAuthorization = denied ? .denied : .granted
                try await laidOut(List { AssistantSettings(context: context) })
            }
            try await laidOut(AssistantEntry(context: context, place: .home))
            try await laidOut(AssistantEntry(context: context, place: .remote))
        }

        @Test func theMirrorScreen() async throws {
            try await laidOut(MirrorScreen(context: try await offlineContext()))
        }
    }
#endif
