import CouchloomCore
import Testing

@testable import CouchloomTransport

/// A WebSocket's upgrade may complete while it is being given up. Whichever comes first, exactly one side
/// has to end the socket: with neither, its connection stays open for good.
@Suite struct SocketStateTests {
    @Test func aSocketThatOpenedFirstIsLeftToWhoeverGivesItUp() {
        let socket = SocketState()
        #expect(socket.open())
        #expect(!socket.giveUp())
        #expect(socket.isOpen)
    }

    @Test func aSocketGivenUpFirstIsClosedWhenItOpens() {
        let socket = SocketState()
        #expect(socket.giveUp())
        #expect(!socket.open())
        #expect(!socket.isOpen)
        #expect(socket.opened.current == .some(.cancelled))
    }

    @Test func atTheSameMomentExactlyOneSideEndsIt() async {
        for _ in 0..<2000 {
            let socket = SocketState()
            async let opened = Task.detached { socket.open() }.value
            async let gaveUp = Task.detached { socket.giveUp() }.value
            let outcome = await (opened, gaveUp)
            #expect(outcome.0 != outcome.1)
        }
    }
}
