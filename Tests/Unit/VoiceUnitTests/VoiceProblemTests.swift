import CouchloomCore
import Foundation
import Testing

@testable import CouchloomVoice

struct VoiceProblemTests {
    @Test(arguments: [
        ("invalid_request", "malformed", VoiceProblem.Code.internalError),
        ("invalid_request", "unexpected", .internalError), ("forbidden", "permission", .notAllowed),
        ("conflict", "busy", .busy), ("conflict", "duplicate", .internalError),
        ("unavailable", "not_installed", .notInstalled), ("unavailable", "outdated", .outdated),
        ("unavailable", "not_configured", .notConfigured), ("unavailable", "disconnected", .disconnected),
        ("unavailable", "locked", .locked), ("unavailable", "assist_gone", .assistantGone),
        ("unavailable", "stalled", .stalled), ("unsupported", "source", .unsupported),
        ("unsupported", "destination", .unsupported), ("unsupported", "encoding", .unsupported),
        ("too_large", "too_long", .tooLong), ("too_large", "overflow", .stalled), ("expired", "no_speech", .noSpeech),
        ("expired", "timeout", .timeout), ("internal", "speech", .speechFailed), ("internal", "intent", .agentFailed),
        ("internal", "internal", .internalError),
        // A later TV with a reason this app does not know.
        ("forbidden", "new", .notAllowed), ("unsupported", "new", .unsupported), ("new", "new", .internalError),
    ])
    func everyErrorHasItsMeaning(_ code: String, _ reason: String, _ expected: VoiceProblem.Code) {
        #expect(VoiceProblem.Code(errorCode: code, reason: reason) == expected)
    }

    @Test(arguments: [
        ("client", nil), ("tv", VoiceProblem.Code.stoppedOnTV), ("locked", .locked), ("revoked", .revoked),
        ("permission", .notAllowed), ("shutdown", .tvShutDown), ("new", .stoppedOnTV),
    ])
    func everyCancellationHasItsMeaning(_ reason: String, _ expected: VoiceProblem.Code?) {
        #expect(VoiceProblem.Code(cancelReason: reason) == expected)
    }

    @Test(arguments: [
        (nil, VoiceProblem.Code.connectionLost), (1000, .connectionLost), (1001, .tvShutDown), (1008, .internalError),
        (1009, .internalError), (4401, .revoked), (4403, .notAllowed), (4408, .internalError), (4409, .stalled),
    ])
    func everyCloseCodeHasItsMeaning(_ code: Int?, _ expected: VoiceProblem.Code) {
        #expect(VoiceProblem.Code(closeCode: code) == expected)
    }

    @Test func aRefusedConnectionSaysWhy() {
        func refused(_ status: Int) -> VoiceProblem {
            VoiceProblem(connecting: TransportError.upgradeRefused(status: status, retryAfter: 7))
        }
        #expect(refused(401) == VoiceProblem(.revoked))
        #expect(refused(403) == VoiceProblem(.notAllowed))
        #expect(refused(404) == VoiceProblem(.unsupported))
        #expect(refused(429) == VoiceProblem(.rateLimited, retryAfter: 7))
        #expect(refused(500) == VoiceProblem(.internalError))
        #expect(VoiceProblem(connecting: TransportError.identityMismatch(presented: nil)).code == .identityChanged)
        #expect(VoiceProblem(connecting: TransportError.unreachable("no route")).code == .offline)
        #expect(VoiceProblem(connecting: TransportError.timedOut).code == .offline)
        #expect(VoiceProblem(connecting: CancellationError()).code == .offline)
    }

    @Test func aMicrophoneThatEndsSaysWhy() {
        #expect(VoiceProblem(microphone: MicrophoneError.notAuthorized).code == .microphoneNotPermitted)
        #expect(VoiceProblem(microphone: MicrophoneError.interrupted).code == .microphoneInterrupted)
        #expect(VoiceProblem(microphone: MicrophoneError.noInput).code == .microphoneUnavailable)
        #expect(VoiceProblem(microphone: MicrophoneError.failed("x")).code == .microphoneUnavailable)
        #expect(VoiceProblem(microphone: CancellationError()).code == .microphoneUnavailable)
    }
}
