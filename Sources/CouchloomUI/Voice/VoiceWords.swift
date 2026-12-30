import CouchloomFeatures

#if os(iOS)
    import UIKit
#endif

/// "iPhone" or "iPad", where a sentence is about this device's own system.
enum ThisDevice {
    @MainActor static var name: String {
        #if os(iOS)
            UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
            "iPhone"
        #endif
    }
}

/// How the app speaks about the TV's assistant, in the Android app's words.
enum VoiceWords {
    /// A heading and the sentence under it.
    struct Message: Equatable {
        var heading: String
        var note: String?

        init(_ heading: String, _ note: String? = nil) {
            self.heading = heading
            self.note = note
        }
    }

    private static let mayHaveRun = "The request may already have been carried out. Check before you ask again."
    /// Shown after cancelling a request the assistant may already have had.
    static let canceledLate = "Canceled. If the assistant already had the request, it may still be carried out."
    static let nothingSaid = "The assistant finished without saying anything."
    static let microphoneInUse =
        "On only while you speak. A wired or USB headset works too, a Bluetooth one doesn’t."
    static let whereAnswersGo =
        "Answers are spoken on the TV or not at all, never on this phone. While you ask, a film on the TV keeps playing, turned down."

    // MARK: Why it cannot be used

    static func block(_ block: AssistantBlock, tv: String) -> Message {
        switch block {
        case .offline: Message("Not connected to \(tv)", "Check that the TV is on and that this phone can reach it.")
        case .notAllowed: notAllowed(tv)
        case .unavailable(let reason): unavailable(reason, tv)
        case .nothingOffered:
            Message("Not offered by this TV", "\(tv) takes neither speech nor typed requests from this phone.")
        }
    }

    private static func notAllowed(_ tv: String) -> Message {
        Message(
            "Not allowed for this phone",
            "The owner can turn it on at \(tv): open Couchloom Cast there and choose Phones, then this phone. "
                + "The switches are Use the assistant, Speak through this phone and Type requests.")
    }

    private static func unavailable(_ reason: AssistantReason, _ tv: String) -> Message {
        switch reason {
        case .notInstalled: Message("No assistant on this TV", "Couchloom Assist isn’t installed on \(tv).")
        case .outdated:
            Message(
                "Update the assistant on the TV", "Couchloom Assist on \(tv) can’t take requests from a phone yet.")
        case .notConfigured:
            Message(
                "The assistant isn’t set up", "Couchloom Assist on \(tv) has to be connected to Home Assistant first.")
        case .disconnected:
            Message("Home Assistant isn’t connected", "The assistant on \(tv) can’t reach Home Assistant right now.")
        case .locked: Message("The TV is locked", "Unlock \(tv) to use the assistant.")
        case .other: Message("The assistant isn’t available", "\(tv) can’t take requests right now.")
        }
    }

    // MARK: What went wrong

    static func problem(_ problem: AssistantProblem, tv: String, device: String) -> Message {
        var message = sentence(problem, tv, device)
        if problem.mayHaveBeenCarriedOut {
            message.note = [message.note, mayHaveRun].compactMap(\.self).joined(separator: " ")
        }
        return message
    }

    private static func sentence(_ problem: AssistantProblem, _ tv: String, _ device: String) -> Message {
        switch problem.code {
        case .notAllowed: notAllowed(tv)
        case .revoked:
            Message(
                "This phone is no longer paired",
                "\(tv) removed it, which ended the request. Pair it again to use the assistant.")
        case .identityChanged:
            Message("TV identity changed", "What answered isn’t the \(tv) you approved. Nothing was sent.")
        case .busy: Message("The assistant is in use", "Someone else is talking to it. Try again in a moment.")
        case .rateLimited: Message("Too many requests", "Wait a minute, then try again.")
        case .notInstalled: unavailable(.notInstalled, tv)
        case .outdated: unavailable(.outdated, tv)
        case .notConfigured: unavailable(.notConfigured, tv)
        case .disconnected: unavailable(.disconnected, tv)
        case .locked: unavailable(.locked, tv)
        case .assistantGone: Message("The assistant stopped", "Couchloom Assist on \(tv) stopped before it answered.")
        case .stalled:
            Message("That took too long to get through", problem.message ?? "Your request wasn’t understood.")
        case .unsupported: Message("Not offered by this TV", "\(tv) can’t take this kind of request.")
        case .tooLong: Message("That was too long", "Say it in fewer words.")
        case .noSpeech: Message("Nothing was heard", "Tap the button and speak, or hold it while you talk.")
        case .timeout: Message("No answer in time", "It took too long to get an answer.")
        case .speechFailed: Message("That wasn’t understood", "Home Assistant couldn’t turn the speech into text.")
        case .agentFailed: Message("No answer", "Home Assistant couldn’t handle the request.")
        case .internalError: Message("Something went wrong on the TV", "The request wasn’t finished.")
        case .offline:
            Message(
                "\(tv) didn’t answer",
                "Your request wasn’t sent. Check that the TV is on and that this phone can reach it.")
        case .connectionLost:
            Message("The connection was lost", "\(tv) stopped answering before the request was finished.")
        case .stoppedOnTV:
            Message("Stopped at the TV", "Someone at \(tv) stopped the request or used the assistant there.")
        case .tvShutDown:
            Message("Couchloom Cast is restarting", "\(tv) ended the request. Try again in a moment.")
        case .microphoneNotOptedIn:
            Message("The microphone is off", "Turn on \(microphoneSwitch(device)) in More to speak.")
        case .microphoneNotPermitted: permission(isDenied: true)
        case .microphoneUnavailable: Message("The microphone didn’t start", "Another app may be using it.")
        case .microphoneInterrupted:
            Message("The microphone was interrupted", "A call, Siri or another app took it, or it was unplugged.")
        }
    }

    // MARK: The microphone

    static func microphoneSwitch(_ device: String) -> String { "Use this \(device)’s microphone" }

    static func optIn(tv: String, device: String) -> Message {
        Message(
            "\(microphoneSwitch(device)) for the assistant?",
            "While you speak to the assistant, your voice goes to \(tv) and from there to Home Assistant, which turns it into text. "
                + "The microphone is on only from your press until you finish, and nothing is recorded to a file.")
    }

    static func permission(isDenied: Bool) -> Message {
        isDenied
            ? Message(
                "Microphone not allowed",
                "iOS isn’t letting Couchloom Cast use the microphone. In Settings, turn on Microphone for Couchloom Cast. Typed requests work without it."
            )
            : Message("Allow the microphone", "iOS asks once whether Couchloom Cast may use it.")
    }

    // MARK: A request

    /// What the panel says.
    @MainActor static func panel(_ model: AssistantModel, device: String) -> Message {
        let tv = model.context.tv.tv.name
        switch model.step {
        case .blocked(let block): return self.block(block, tv: tv)
        case .typing: return Message("Type to the assistant")
        case .optIn: return optIn(tv: tv, device: device)
        case .permission(let isDenied): return permission(isDenied: isDenied)
        case .turn: return turn(model, tv, device)
        }
    }

    @MainActor private static func turn(_ model: AssistantModel, _ tv: String, _ device: String) -> Message {
        switch model.state.phase {
        case .idle:
            Message("Ask the assistant", model.canSpeak ? "Tap to speak, or hold the button while you talk." : nil)
        case .connecting:
            model.typed == nil ? Message("Connecting…", "Keep talking. The microphone is on.") : Message("Sending…")
        case .listening:
            Message("Listening…", model.state.isHeld ? "Let go to send." : "Tap the button to send now.")
        case .processing, .executing: Message("Thinking…")
        case .responding: Message(model.destination == .tv ? "Answering on \(tv)…" : "Answering…")
        case .ended(.answered):
            model.canAnswer ? Message("Your answer?", "The assistant asked you something.") : Message("Answer")
        case .ended(.failed(let problem)): self.problem(problem, tv: tv, device: device)
        // The person did not choose to stop: that closes the panel.
        case .ended(.cancelled(let mayHaveBeenCarriedOut)):
            Message(
                "Request stopped",
                mayHaveBeenCarriedOut
                    ? mayHaveRun
                    : "You were interrupted before you finished, so nothing was carried out. Press the button to speak again."
            )
        }
    }

    // MARK: The button and the destination

    /// What VoiceOver says of the button on Home and the remote.
    @MainActor static func button(_ model: AssistantModel) -> (label: String, value: String) {
        let tv = model.context.tv.tv.name
        if let block = model.block {
            return ("Talk to the assistant", "Not available: \(self.block(block, tv: tv).heading)")
        }
        guard model.canSpeak else { return ("Type to the assistant", "Tap to type") }
        return (
            "Talk to the assistant",
            model.isLive ? "Tap to speak, or hold while you talk" : "Tap to set up the microphone"
        )
    }

    static func destination(_ destination: AssistantDestination, tv: String) -> String {
        switch destination {
        case .tv: "\(tv) shows it, and speaks it if that’s on there"
        case .silent: "Only as text on this phone"
        }
    }
}
