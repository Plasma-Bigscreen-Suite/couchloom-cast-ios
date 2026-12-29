import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomClient

@Suite struct OutgoingCommandTests {
    private let cast = CastCommand(commandID: "command-1", tvID: "tv", previewID: "pv", action: .playNow)

    private func result(_ status: CastStatus, _ revision: Int, item: String? = nil, _ detail: CastDetail? = nil)
        -> CommandResult
    {
        CommandResult(commandID: "command-1", status: status, itemID: item, revision: revision, detail: detail)
    }

    private func news(_ status: CastStatus, _ revision: Int, id: String = "command-1") -> CommandUpdate {
        CommandUpdate(change: CommandChange(commandID: id, status: status), revision: revision)
    }

    private func made(_ changes: (inout OutgoingCommand) -> Void) -> OutgoingCommand {
        var command = OutgoingCommand(command: cast)
        changes(&command)
        return command
    }

    private func refusal(_ code: ErrorCode, command: CommandResult? = nil) -> ReceiverError {
        .refused(Refusal(code: code, status: 409, command: command))
    }

    @Test func newsThatOvertakesTheAnswerWins() {
        let command = made {
            $0.heard(news(.playing, 9))
            $0.answered(result(.opening, 7, item: "i-1"))
        }
        #expect(command.stage == .playing && command.result?.itemID == "i-1")
    }

    @Test func afterAReconnectWhateverComesIsNewer() {
        let command = made {
            $0.heard(news(.opening, 90))
            $0.reconnected()
            $0.answered(result(.playing, 2))
        }
        #expect(command.stage == .playing)
    }

    @Test func newsAboutAnotherCast() {
        #expect(made { $0.heard(news(.playing, 9, id: "command-2")) }.stage == .sending)
    }

    @Test func aLostAnswer() {
        for error in [ReceiverError.unreachable, .timedOut, .unreadable, .cancelled] {
            #expect(made { $0.failed(error) }.stage == .checking)
        }
        #expect(made { $0.failed(.identityChanged(presented: nil)) }.stage == .notReceived, "nothing was sent")
        let taken = made {
            $0.heard(news(.opening, 3))
            $0.failed(.unreachable)
            $0.lookupFailed(refusal(.notFound))
        }
        #expect(taken.stage == .opening, "what the TV has taken stays taken")
    }

    @Test func lookingItUp() {
        #expect(
            made {
                $0.failed(.unreachable)
                $0.lookupFailed(.unreachable)
            }.stage == .checking)
        #expect(
            made {
                $0.failed(.unreachable)
                $0.lookupFailed(refusal(.notFound))
            }.stage == .notReceived)
    }

    private func again(_ changes: (inout OutgoingCommand) -> Void) -> OutgoingCommand {
        made {
            $0.failed(.unreachable)
            $0.lookupFailed(refusal(.notFound))
            let sent = $0.sendAgain()
            #expect(sent)
            #expect($0.stage == .sending && $0.resent)
            changes(&$0)
        }
    }

    @Test func sentAgain() {
        #expect(again { $0.answered(result(.opening, 1)) }.stage == .opening)
        for code in [ErrorCode.conflict, .expired] {
            let doubt = again {
                $0.failed(refusal(code))
                $0.lookupFailed(refusal(.notFound))
                let sent = $0.sendAgain()
                #expect(!sent, "it may have opened the first time")
            }
            #expect(doubt.stage == .unconfirmed)
        }
        #expect(again { $0.failed(refusal(.conflict, command: result(.playing, 4))) }.stage == .playing)
        #expect(again { $0.failed(refusal(.forbidden)) }.stage == .failed)
        #expect(made { $0.failed(refusal(.conflict)) }.stage == .failed)
    }

    @Test func givenUpUntilTheTVSaysMore() {
        let given = made {
            $0.answered(result(.opening, 1))
            $0.givenUp()
            $0.answered(result(.opening, 2))
        }
        #expect(given.stage == .unconfirmed, "the same again is nothing new")
        var command = given
        command.answered(result(.playing, 3))
        #expect(command.stage == .playing)
        command = given
        command.heard(news(.opening, 3))
        #expect(command.stage == .opening)
    }

    @Test(arguments: [
        (CastStatus.queued, CastStage.queued), (.awaitingApproval, .awaitingApproval), (.opening, .opening),
        (.ready, .ready), (.playing, .playing), (.paused, .paused), (.ended, .ended), (.declined, .declined),
        (.expired, .expired), (.canceled, .canceled), (.failed, .failed),
        (CastStatus(rawValue: "levitating"), .opening),
    ])
    func stages(_ status: CastStatus, _ stage: CastStage) {
        #expect(made { $0.answered(result(status, 1)) }.stage == stage)
    }

    @Test func stagesWithDetail() {
        func stage(_ status: CastStatus, _ detail: CastDetail) -> CastStage {
            made { $0.answered(result(status, 1, detail)) }.stage
        }
        let partial = CastDetail(code: "playing", message: "", partial: .init(code: "ui_not_opened", message: ""))
        for status in [CastStatus.playing, .paused, .ready] { #expect(stage(status, partial) == .partial) }
        #expect(stage(.opening, CastDetail(code: "uncertain", message: "")) == .unconfirmed)
        #expect(stage(.opening, CastDetail(code: "x", message: "", phase: .resolving)) == .resolving)
        #expect(stage(.opening, CastDetail(code: "x", message: "", phase: .searching)) == .searching)
        #expect(stage(.opening, CastDetail(code: "x", message: "", phase: .openingApp)) == .opening)
    }

    @Test func whatStagesMean() {
        #expect(CastStage.allCases.filter(\.isSuccess) == [.queued, .ready, .playing, .paused])
        #expect(
            CastStage.allCases.filter(\.isPending)
                == [.sending, .checking, .awaitingApproval, .resolving, .opening, .searching])
    }

    /// Every time the TV says something new, its silence begins again.
    @Test func silenceIsCountedFromTheLastNews() async throws {
        @Sendable func answer(_ phase: String) -> HTTPResponse {
            let detail: JSON = ["code": "x", "message": "", "phase": .string(phase)]
            return
                (["command_id": "command-1", "status": "opening", "revision": 1, "detail": detail] as JSON).response
        }
        let looks = Box(0)
        let transport = StubTransport { request in
            guard request.method == "GET" else { return answer("resolving") }
            let count = looks.change { count -> Int in
                count += 1
                return count
            }
            return answer(count < 6 ? "resolving" : "searching")
        }
        let client = HTTPReceiverClient(transport: transport, timing: atOnce)
        let delivery = CommandDelivery(
            command: cast, client: client, events: EventStream(client: client, tvID: "tv"), timing: atOnce)
        await delivery.start()
        let last = await delivery.states().first { $0.unconfirmed }
        #expect(last?.result?.detail?.phase == .searching)
        #expect(looks.value == 6 + 12)
        await delivery.stop()
    }
}
