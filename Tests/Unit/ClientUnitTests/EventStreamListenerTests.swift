import CouchloomCore
import Testing

@testable import CouchloomClient

@Suite struct EventStreamListenerTests {
    /// Cancelling a task runs the end of the stream it reads while the runtime holds that task, and a
    /// change that is just being told wants to wake the same task. Neither may wait for the other.
    @Test(.timeLimit(.minutes(1))) func aListenerMayStopWhileAChangeIsTold() async {
        let events = EventStream(client: HTTPReceiverClient(transport: StubTransport(), timing: atOnce), tvID: "tv")
        let hold = events.hold()
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for _ in 0..<20_000 {
                    events.suspend()
                    events.resume()
                }
            }
            for _ in 0..<3 {
                group.addTask {
                    for _ in 0..<3_000 {
                        let listener = Task { for await _ in events.states() {} }
                        await Task.yield()
                        listener.cancel()
                        await listener.value
                    }
                }
            }
        }
        events.suspend()
        hold.release()
        #expect(events.current.connection == .idle)
    }
}
