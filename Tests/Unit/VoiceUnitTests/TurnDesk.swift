import CouchloomCore
import Foundation

@testable import CouchloomVoice

/// A turn's rules on a virtual clock, with everything they asked for written down.
struct TurnDesk {
    static let commandID = "fixture-voice-command-0001"

    var machine: VoiceTurnMachine
    private(set) var now = Duration.zero
    /// Everything but the states, in order.
    private(set) var effects: [VoiceTurnMachine.Effect] = []
    private(set) var states: [VoiceTurnState] = []
    /// Whether the TV answers pings, at once.
    var tvIsThere = true

    init(
        destination: VoiceDestination = .tv, newConversation: Bool = false, optIn: Bool = true,
        commandID: String = commandID
    ) {
        machine = VoiceTurnMachine(
            destination: destination, newConversation: newConversation, microphoneOptIn: optIn, commandID: commandID)
    }

    mutating func on(_ event: VoiceTurnMachine.Event) {
        for effect in machine.handle(event, at: now) {
            if case .show(let state) = effect { states.append(state) } else { effects.append(effect) }
            if effect == .ping, tvIsThere { on(.pong) }
        }
    }

    /// Lets time pass, waking the turn at each of its deadlines.
    mutating func pass(_ milliseconds: Int) {
        let end = now + .milliseconds(milliseconds)
        while let due = machine.deadline, due <= end {
            now = max(now, due)
            on(.tick)
        }
        now = end
    }

    /// Records for so long at the speed of speech, in pieces of 20 ms, and the network takes it all.
    mutating func speak(_ milliseconds: Int, sent: Bool = true) {
        for piece in 0..<(milliseconds / 20) {
            pass(20)
            let before = report.sentBytes
            on(.sound(Data(repeating: UInt8(piece % 251), count: 640)))
            if sent, report.sentBytes > before { on(.sent(report.sentBytes - before)) }
        }
    }

    mutating func hear(_ fixture: String) throws { on(.received(try voiceMessage(fixture))) }

    var state: VoiceTurnState { machine.state }
    var report: VoiceTurnReport { machine.report }
    var problem: VoiceProblem? {
        if case .failed(let problem) = state.outcome { problem } else { nil }
    }
    var isFinished: Bool { count { if case .finished = $0 { true } else { false } } == 1 }
    /// `type` of every text message sent.
    var said: [String] {
        effects.compactMap {
            guard case .send(.text(let text)) = $0 else { return nil }
            return (try? jsonObject(text))?["type"] as? String
        }
    }
    var frames: [Data] {
        effects.compactMap { if case .send(.binary(let data)) = $0 { data } else { nil } }
    }

    func count(_ matches: (VoiceTurnMachine.Effect) -> Bool) -> Int { effects.filter(matches).count }

    // Turns that got somewhere.

    static func tapped() -> TurnDesk {
        var desk = TurnDesk()
        desk.on(.press)
        desk.on(.microphoneStarted)
        desk.pass(100)
        desk.on(.release)
        return desk
    }

    static func tapListening() throws -> TurnDesk {
        var desk = tapped()
        desk.on(.socketOpen)
        try desk.hear("ready-listening")
        return desk
    }

    static func holdListening() throws -> TurnDesk {
        var desk = TurnDesk()
        desk.on(.press)
        desk.on(.socketOpen)
        desk.pass(400)
        try desk.hear("ready-listening")
        return desk
    }

    static func speechSent() throws -> TurnDesk {
        var desk = try tapListening()
        desk.speak(100)
        desk.on(.press)
        desk.pass(200)
        desk.on(.microphoneEnded(nil))
        return desk
    }

    static func text(_ text: String = "turn off the hallway light") throws -> TurnDesk {
        var desk = TurnDesk(destination: .silent, commandID: "fixture-voice-command-0003")
        desk.on(.text(try VoiceRequestText(text)))
        return desk
    }
}
